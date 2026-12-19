import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../chrome.dart';
import '../haptics.dart';
import '../image_url.dart';
import '../models.dart';
import '../motion.dart';
import '../playback.dart';
import '../video_surface.dart';
import 'smart_image.dart';

String _clock(Duration duration) {
  final seconds = duration.inSeconds;
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final rest = (seconds % 60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:${minutes.toString().padLeft(2, '0')}:$rest' : '$minutes:$rest';
}

/// Resolves and opens an audio player with weibo.com's recovery sequence:
/// 1. Try [initial] directly when signed and unexpired; otherwise fetch the post from weibo.com.
/// 2. On failure, refresh the failing URL's signature via `createCert` → `getSsigUrl`.
/// 3. If we hadn't fetched a fresh clip yet, fetch the post from weibo.com and (if needed) refresh
///    that URL's signature too.
///
/// Pure helper so the fallback order and URL deduplication can be unit-tested without a platform
/// player.
Future<T> resolveAudioPlayback<T>({
  required AudioClip initial,
  required DateTime now,
  required Future<AudioClip?> Function() fetchClip,
  required Future<String?> Function(String url) refreshSsig,
  required Future<T> Function(String url) open,
}) async {
  final tried = <String>{};
  Object? lastError;

  Future<T?> tryOpen(String? rawUrl) async {
    final url = secureUrl(rawUrl);
    if (url.isEmpty || !tried.add(url)) return null;
    try {
      return await open(url);
    } catch (error) {
      lastError = error;
      return null;
    }
  }

  Future<T?> tryWithSsigFallback(String rawUrl) async {
    final url = secureUrl(rawUrl);
    if (url.isEmpty) return null;
    final direct = await tryOpen(url);
    if (direct != null) return direct;
    String? refreshed;
    try {
      refreshed = await refreshSsig(url);
    } catch (_) {
      refreshed = null;
    }
    return tryOpen(refreshed);
  }

  var fetchedFresh = false;
  String primary;
  if (initial.signed && !signedUrlExpired(initial.url, now)) {
    primary = initial.url;
  } else {
    fetchedFresh = true;
    final fresh = await fetchClip();
    primary = (fresh != null && fresh.url.isNotEmpty) ? fresh.url : initial.url;
  }

  final first = await tryWithSsigFallback(primary);
  if (first != null) return first;

  if (!fetchedFresh) {
    final fresh = await fetchClip();
    if (fresh != null && fresh.url.isNotEmpty) {
      final second = await tryWithSsigFallback(fresh.url);
      if (second != null) return second;
    }
  }

  throw lastError ?? StateError('no address');
}

/// A post's sound, played in place: a voice post's recording with what Weibo heard, or a podcast
/// card. Only one plays at a time.
class AudioCard extends StatefulWidget {
  const AudioCard({super.key, required this.audio, required this.statusId});

  final AudioClip audio;

  /// The post it belongs to, asked again for a signed address when [audio] has none.
  final String statusId;

  @override
  State<AudioCard> createState() => _AudioCardState();
}

class _AudioCardState extends State<AudioCard> {
  VideoPlayerController? _controller;
  bool _loading = false;
  bool _failed = false;
  bool _transcriptOpen = false;

  /// weibo.com's copy of the sound: a signed address, and the transcript m.weibo.cn leaves out.
  AudioClip? _fetched;
  Future<AudioClip?>? _fetching;

  /// Where the bar was dragged to before anything was loaded; playback starts there.
  Duration? _pendingSeek;

  AudioClip get _audio {
    final fetched = _fetched;
    if (fetched == null) return widget.audio;
    final audio = widget.audio;
    return AudioClip(
      url: fetched.url,
      title: audio.title,
      author: audio.author ?? fetched.author,
      coverUrl: audio.coverUrl ?? fetched.coverUrl,
      durationMs: audio.durationMs > 0 ? audio.durationMs : fetched.durationMs,
      transcript: audio.transcript ?? fetched.transcript,
      voice: audio.voice,
    );
  }

  @override
  void initState() {
    super.initState();
    Playback.instance.register(this, _makeQuiet);
    // A voice post from m.weibo.cn has neither a playable address nor its transcript.
    if (widget.audio.voice && widget.audio.url.isEmpty) _fetch();
  }

  @override
  void didUpdateWidget(covariant AudioCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.statusId != widget.statusId) {
      if (Playback.instance.holds(this)) Playback.instance.paused(this);
      _controller?.removeListener(_onTick);
      _controller?.dispose();
      _controller = null;
      _fetched = null;
      _fetching = null;
      _pendingSeek = null;
      _loading = false;
      _failed = false;
      if (widget.audio.voice && widget.audio.url.isEmpty) _fetch();
    }
  }

  AudioClip _withUrl(String url) {
    final current = _audio;
    return AudioClip(
      url: url,
      title: current.title,
      author: current.author,
      coverUrl: current.coverUrl,
      durationMs: current.durationMs,
      transcript: current.transcript,
      voice: current.voice,
    );
  }

  Future<AudioClip?> _fetch({bool force = false}) {
    if (!force && _fetching != null) return _fetching!;
    final request = () async {
      try {
        final clip = await WeiboApi.instance.audioClip(widget.statusId);
        if (clip != null && clip.url.isNotEmpty && mounted) setState(() => _fetched = clip);
        return clip;
      } catch (_) {
        return null;
      } finally {
        if (_fetching != null) _fetching = null;
      }
    }();
    return _fetching = request;
  }

  Future<String?> _refreshSsig(String url) async {
    final refreshed = await WeiboApi.instance.refreshMediaUrl(url);
    if (refreshed != null && refreshed.isNotEmpty && mounted) {
      setState(() => _fetched = _withUrl(refreshed));
    }
    return refreshed;
  }

  @override
  void dispose() {
    Playback.instance.release(this);
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  void _onTick() {
    final value = _controller?.value;
    if (value == null || !mounted) return;
    if (value.isCompleted && !value.isPlaying) {
      Playback.instance.paused(this);
      _controller!.seekTo(Duration.zero);
      _controller!.pause();
    } else if (!value.isPlaying && Playback.instance.holds(this)) {
      Playback.instance.paused(this);
    }
    setState(() {});
  }

  Future<VideoPlayerController> _open(String url) async {
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(secureUrl(url)),
      httpHeaders: weiboImageHeaders(url),
      videoPlayerOptions: videoAudioOptions(),
    );
    try {
      await controller.initialize();
      return controller;
    } catch (_) {
      await controller.dispose();
      rethrow;
    }
  }

  Future<void> _toggle() async {
    Haptic.selection.play();
    final controller = _controller;
    if (controller != null) {
      if (controller.value.isPlaying) {
        await controller.pause();
        Playback.instance.paused(this);
      } else {
        Playback.instance.claim(this);
        await controller.play();
      }
      return;
    }
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final opened = await resolveAudioPlayback<VideoPlayerController>(
        initial: _audio,
        now: DateTime.now(),
        fetchClip: () => _fetch(force: true),
        refreshSsig: _refreshSsig,
        open: _open,
      );
      if (!mounted) {
        opened.dispose();
        return;
      }
      opened.addListener(_onTick);
      _controller = opened;
      Playback.instance.claim(this);
      final seek = _pendingSeek;
      _pendingSeek = null;
      if (seek != null) await opened.seekTo(seek);
      await opened.play();
    } catch (_) {
      Haptic.error.play();
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _makeQuiet() => _controller?.pause();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final audio = _audio;
    final value = _controller?.value;
    final playing = value?.isPlaying ?? false;
    final total = (value?.duration ?? Duration.zero) > Duration.zero
        ? value!.duration
        : Duration(milliseconds: audio.durationMs);
    final position = value?.position ?? _pendingSeek ?? Duration.zero;
    final details = [
      if (audio.author != null && audio.author!.isNotEmpty) audio.author!,
      if (_failed) '播放失败，点按重试' else if (total > Duration.zero) '${_clock(position)} / ${_clock(total)}',
    ].join(' · ');
    final transcript = audio.transcript;
    return Material(
      color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.65),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _toggle,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _Cover(url: audio.coverUrl, voice: audio.voice, playing: playing, loading: _loading),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          audio.title.isEmpty ? '音频' : audio.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          details.isEmpty ? (audio.voice ? '语音' : '音频') : details,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall?.copyWith(color: _failed ? scheme.error : scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                    size: 34,
                    color: scheme.primary,
                  ),
                ],
              ),
              if (total > Duration.zero)
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                  ),
                  child: SizedBox(
                    height: 22,
                    child: Slider(
                      value: (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0),
                      onChanged: (fraction) {
                        final to = Duration(milliseconds: (total.inMilliseconds * fraction).round());
                        final controller = _controller;
                        if (controller != null) {
                          controller.seekTo(to);
                        } else {
                          setState(() => _pendingSeek = to);
                        }
                      },
                      onChangeEnd: (_) {
                        if (_controller == null) _toggle();
                      },
                    ),
                  ),
                ),
              if (transcript != null && transcript.isNotEmpty) ...[
                const SizedBox(height: 7),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _transcriptOpen = !_transcriptOpen),
                  child: AnimatedSize(
                    duration: InfMotion.content,
                    curve: InfMotion.emphasized,
                    alignment: Alignment.topLeft,
                    child: Text(
                      transcript,
                      maxLines: _transcriptOpen ? null : 2,
                      overflow: _transcriptOpen ? null : TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.url, required this.voice, required this.playing, required this.loading});

  final String? url;
  final bool voice;
  final bool playing;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: 48,
        height: 48,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url != null)
              SmartImage(url: url, fit: BoxFit.cover)
            else
              ColoredBox(
                color: scheme.primaryContainer,
                child: Icon(
                  voice ? Icons.mic_rounded : Icons.headphones_rounded,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            if (loading)
              const ColoredBox(
                color: Colors.black38,
                child: Center(
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                ),
              )
            else if (playing)
              const ColoredBox(
                color: Colors.black26,
                child: Icon(Icons.graphic_eq_rounded, color: Colors.white),
              ),
          ],
        ),
      ),
    );
  }
}
