import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('toStatus parses picture hdr_url from weibo.com pic_infos', () {
    final status = toStatus({
      'id': '5328586715437081',
      'text': 'HDR photo test',
      'user': {'id': 1, 'screen_name': 'tester'},
      'pic_ids': ['pid1'],
      'pic_infos': {
        'pid1': {
          'bmiddle': {'url': 'https://wx4.sinaimg.cn/wap360/pid1.jpg', 'width': 254, 'height': 360},
          'original': {
            'url': 'https://wx4.sinaimg.cn/orj1080/pid1.jpg',
            'hdr_url': 'https://wx4.sinaimg.cn/hdr1080/pid1.jpg',
            'width': 1080,
            'height': 1529,
          },
          'mw2000': {
            'url': 'https://wx4.sinaimg.cn/mw2000/pid1.jpg',
            'hdr_url': 'https://wx4.sinaimg.cn/hdr2000/pid1.jpg',
            'width': 1808,
            'height': 2560,
          },
          'largest': {
            'url': 'https://wx4.sinaimg.cn/large/pid1.jpg',
            'hdr_url': 'https://wx4.sinaimg.cn/hdrlarge/pid1.jpg',
            'width': 1808,
            'height': 2560,
          },
          'type': 'pic',
        },
      },
    });
    expect(status, isNotNull);
    expect(status!.media, hasLength(1));
    final img = status.media.single;
    expect(img.kind, MediaKind.image);
    expect(img.url, 'https://wx4.sinaimg.cn/mw2000/pid1.jpg');
    expect(img.hdrUrl, 'https://wx4.sinaimg.cn/hdr2000/pid1.jpg');
    expect(img.isHdr, isTrue);
    expect(img.hasHdr, isTrue);
  });

  test('toStatus flags ordinary SDR pictures as non-HDR', () {
    final status = toStatus({
      'id': '100',
      'text': 'SDR photo',
      'user': {'id': 1, 'screen_name': 'tester'},
      'pic_ids': ['pid2'],
      'pic_infos': {
        'pid2': {
          'bmiddle': {'url': 'https://wx4.sinaimg.cn/wap360/pid2.jpg', 'width': 360, 'height': 360},
          'mw2000': {'url': 'https://wx4.sinaimg.cn/mw2000/pid2.jpg', 'width': 1000, 'height': 1000},
          'type': 'pic',
        },
      },
    });
    final img = status!.media.single;
    expect(img.hdrUrl, isNull);
    expect(img.isHdr, isFalse);
    expect(img.hasHdr, isFalse);
  });

  test('toStatus flags HDR video from media_attr even when playback_list is SDR only', () {
    final status = toStatus({
      'id': '5279374880544289',
      'text': '4k 60 HDR',
      'user': {'id': 1, 'screen_name': 'tester'},
      'page_info': {
        'type': 11,
        'object_type': 'video',
        'media_info': {
          'duration': 20.0,
          'mp4_720p_mp4': 'https://f.video.weibocdn.com/sdr720.mp4',
          'media_attr': {'dolby': 'dolby_vision', 'dr': 'HDR'},
          'playback_list': [
            {
              'meta': {'label': 'mp4_1080p', 'quality_index': 1080},
              'play_info': {
                'mime': 'video/mp4',
                'url': 'https://f.video.weibocdn.com/sdr1080.mp4',
                'color_transfer': 'bt709',
                'extension': {'transcode_info': {'origin_video_dr': 'SDR'}},
              },
            },
          ],
        },
      },
    });
    final video = status!.media.single;
    expect(video.kind, MediaKind.video);
    expect(video.url, 'https://f.video.weibocdn.com/sdr1080.mp4');
    expect(video.hdrUrl, isNull);
    expect(video.isHdr, isTrue);
    expect(video.hasHdr, isTrue);
  });

  test('toStatus picks highest quality SDR rendition by resolution then fps then bitrate', () {
    final status = toStatus({
      'id': '201',
      'text': '4k 60 SDR',
      'user': {'id': 1, 'screen_name': 'tester'},
      'page_info': {
        'type': 11,
        'object_type': 'video',
        'media_info': {
          'duration': 28.0,
          'mp4_720p_mp4': 'https://f.video.weibocdn.com/sdr720.mp4',
          'playback_list': [
            {
              'meta': {'label': 'mp4_1080p', 'quality_index': 1080},
              'play_info': {
                'mime': 'video/mp4',
                'url': 'https://f.video.weibocdn.com/sdr1080.mp4',
                'fps': 30,
                'bitrate': 16000000,
                'color_transfer': 'bt709',
              },
            },
            {
              'meta': {'label': 'mp4_1440p60', 'quality_index': 1500},
              'play_info': {
                'mime': 'video/mp4',
                'url': 'https://f.video.weibocdn.com/sdr1440p60.mp4',
                'fps': 60,
                'bitrate': 24000000,
                'color_transfer': 'bt709',
              },
            },
            {
              'meta': {'label': 'scrubber_hd', 'type': 3},
              'play_info': {
                'mime': 'image/jpeg',
                'type': 3,
                'url': 'https://wx1.sinaimg.cn/scrubber.jpg',
              },
            },
          ],
        },
      },
    });
    expect(status!.media.single.url, 'https://f.video.weibocdn.com/sdr1440p60.mp4');
  });

  test('toStatus detects HDR track via dolby_vision flag and video_codecs', () {
    final status = toStatus({
      'id': '202',
      'text': 'DV stream',
      'user': {'id': 1, 'screen_name': 'tester'},
      'page_info': {
        'type': 11,
        'object_type': 'video',
        'media_info': {
          'duration': 15.0,
          'mp4_720p_mp4': 'https://f.video.weibocdn.com/sdr720.mp4',
          'playback_list': [
            {
              'meta': {'label': 'mp4_1080p', 'quality_index': 1080},
              'play_info': {
                'mime': 'video/mp4',
                'url': 'https://f.video.weibocdn.com/dv1080.mp4',
                'video_codecs': 'dvh1.08.04',
                'dolby_vision': true,
              },
            },
          ],
        },
      },
    });
    final video = status!.media.single;
    expect(video.url, 'https://f.video.weibocdn.com/sdr720.mp4');
    expect(video.hdrUrl, 'https://f.video.weibocdn.com/dv1080.mp4');
    expect(video.isHdr, isTrue);
  });

  test('mergeStatusDetails adopts higher-resolution supplemental video', () {
    final base = Status(
      id: '1',
      text: 'video',
      author: const User(id: '1', screenName: 'u'),
      createdAt: DateTime.utc(2026, 1, 1),
      media: const [Media.video('https://f.video.weibocdn.com/a.mp4?label=mp4_hd&template=540x960.24.0')],
    );
    final supplemental = Status(
      id: '1',
      text: 'video',
      author: const User(id: '1', screenName: 'u'),
      createdAt: DateTime.utc(2026, 1, 1),
      media: const [Media.video('https://f.video.weibocdn.com/b.mp4?label=mp4_1440p60&template=1440x2560.60.0')],
    );
    final merged = mergeStatusDetails(base, supplemental);
    expect(merged.media.single.url, supplemental.media.single.url);
  });

  test('toStatus picks highest quality HDR rendition from playback_list', () {
    final status = toStatus({
      'id': '200',
      'text': 'HDR stream',
      'user': {'id': 1, 'screen_name': 'tester'},
      'page_info': {
        'type': 11,
        'object_type': 'video',
        'media_info': {
          'duration': 30.0,
          'mp4_720p_mp4': 'https://f.video.weibocdn.com/sdr720.mp4',
          'playback_list': [
            {
              'meta': {'label': 'mp4_720p_hdr', 'quality_index': 720},
              'play_info': {
                'mime': 'video/mp4',
                'bitrate': 1000,
                'url': 'https://f.video.weibocdn.com/hdr720.mp4',
                'color_transfer': 'smpte2084',
                'extension': {'transcode_info': {'origin_video_dr': 'HDR10'}},
              },
            },
            {
              'meta': {'label': 'mp4_2160p_hdr', 'quality_index': 2160},
              'play_info': {
                'mime': 'video/mp4',
                'bitrate': 5000,
                'url': 'https://f.video.weibocdn.com/hdr2160.mp4',
                'color_transfer': 'arib-std-b67',
                'extension': {'transcode_info': {'origin_video_dr': 'HDR'}},
              },
            },
            {
              'meta': {'label': 'scrubber_hd'},
              'play_info': {
                'mime': 'image/jpeg',
                'url': 'https://wx1.sinaimg.cn/scrubber.jpg',
                'extension': {'transcode_info': {'origin_video_dr': 'HDR'}},
              },
            },
          ],
        },
      },
    });
    final video = status!.media.single;
    expect(video.url, 'https://f.video.weibocdn.com/sdr720.mp4');
    expect(video.hdrUrl, 'https://f.video.weibocdn.com/hdr2160.mp4');
    expect(video.isHdr, isTrue);
  });

  test('mergeStatusDetails adopts supplemental media carrying HDR metadata', () {
    final base = Status(
      id: '1',
      text: 'photo',
      author: const User(id: '1', screenName: 'u'),
      createdAt: DateTime.utc(2026, 1, 1),
      media: const [Media.image('https://wx4.sinaimg.cn/mw2000/p.jpg')],
    );
    final supplemental = Status(
      id: '1',
      text: 'photo',
      author: const User(id: '1', screenName: 'u'),
      createdAt: DateTime.utc(2026, 1, 1),
      media: const [
        Media.image(
          'https://wx4.sinaimg.cn/mw2000/p.jpg',
          hdrUrl: 'https://wx4.sinaimg.cn/hdr2000/p.jpg',
          isHdr: true,
        ),
      ],
    );
    final merged = mergeStatusDetails(base, supplemental);
    expect(merged.media.single.hdrUrl, 'https://wx4.sinaimg.cn/hdr2000/p.jpg');
    expect(merged.media.single.isHdr, isTrue);
  });

  test('Prefs.hdrDisplay defaults to false and persists changes', () async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
    expect(Prefs.instance.hdrDisplay, isFalse);
    await Prefs.instance.setHdrDisplay(true);
    expect(Prefs.instance.hdrDisplay, isTrue);
  });
}
