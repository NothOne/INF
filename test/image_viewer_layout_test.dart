import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/image_url.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/widgets/viewer_hero.dart';
import 'package:inf_flutter/features/media/image_viewer_page.dart';
import 'package:inf_flutter/features/media/video_page.dart' show VideoSpeedBoostPill;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('viewerPictureBox', () {
    const phone = Size(434, 943);
    const tablet = Size(800, 1280);
    const landscape = Size(1280, 800);

    test('a phone keeps a long picture at full width and fits the rest to the width', () {
      expect(viewerPictureBox(phone, 0.2), (long: true, box: const Size(434, 2170)));
      expect(viewerPictureBox(phone, 0.75), (long: false, box: const Size(434, 434 / 0.75)));
    });

    test('a tablet in landscape scrolls a long picture in a column the width of the short side', () {
      expect(viewerPictureBox(landscape, 0.2), (long: true, box: const Size(800, 4000)));
      expect(viewerPictureBox(tablet, 0.2), (long: true, box: const Size(800, 4000)));
    });

    test('a tablet in landscape fits an ordinary portrait photo whole instead of scrolling it', () {
      expect(viewerPictureBox(landscape, 0.75), (long: false, box: const Size(600, 800)));
      expect(viewerPictureBox(landscape, 1.5), (long: false, box: const Size(1200, 800)));
    });

    test('an unknown shape fills the screen', () {
      expect(viewerPictureBox(tablet, 0), (long: false, box: tablet));
    });
  });

  group('viewerDecodeWidth', () {
    test('a picture within the texture limit decodes at its own size', () {
      expect(viewerDecodeWidth(width: 1216, height: 7000, original: false, maxTexture: 8192), isNull);
      expect(viewerDecodeWidth(width: 0, height: 0, original: false, maxTexture: 8192), isNull);
    });

    test('a picture taller than the limit is decoded narrower, keeping its shape', () {
      final width = viewerDecodeWidth(width: 1216, height: 14000, original: false, maxTexture: 8192)!;
      expect(width * 14000 / 1216, lessThanOrEqualTo(8192));
      expect(width * 14000 / 1216, greaterThan(7500));
      expect(viewerDecodeWidth(width: 1216, height: 14000, original: false, maxTexture: 16384), isNull);
    });

    test('an original is capped at 4096 wide', () {
      expect(viewerDecodeWidth(width: 6000, height: 4000, original: true, maxTexture: 16384), 4096);
      expect(viewerDecodeWidth(width: 6000, height: 4000, original: false, maxTexture: 16384), isNull);
    });
  });

  group('viewerHeroTags', () {
    final media = [
      const Media.image('a'),
      const Media.video('v'),
      const Media.image('b'),
    ];

    test('an indexed grid tag names every media item (pictures and videos) in order', () {
      expect(viewerHeroTags('img-1-0', media, 0), ['img-1-0', 'img-1-1', 'img-1-2']);
      expect(viewerHeroTags('img-1-1', media, 1), ['img-1-0', 'img-1-1', 'img-1-2']);
    });

    test('a link tag stands for the one picture it was tapped on', () {
      expect(viewerHeroTags('link-img-comment-9-2', media, 2), [null, null, 'link-img-comment-9-2']);
      expect(viewerHeroTags(null, media, 0), [null, null, null]);
    });
  });

  test('signedUrlExpired reads the CDN Expires time', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000);
    expect(signedUrlExpired('https://f.video.weibocdn.com/o0/x.mp4?Expires=1699999999&ssig=a', now), isTrue);
    expect(signedUrlExpired('https://f.video.weibocdn.com/o0/x.mp4?Expires=1700003600&ssig=a', now), isFalse);
    expect(signedUrlExpired('https://f.video.weibocdn.com/o0/x.mp4', now), isFalse);
  });

  testWidgets('ImageViewerPage omits top action buttons, shows counter only while swiping, and closes on tap',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
    final navigator = GlobalKey<NavigatorState>();
    const media = [Media.image(''), Media.image(''), Media.image('')];
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('feed')),
    ));
    navigator.currentState!.push(PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (_, _, _) => const ImageViewerPage(
        images: media,
        heroTags: [null, null, null],
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Top close / share / download buttons are gone.
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.byIcon(Icons.ios_share_rounded), findsNothing);
    expect(find.byIcon(Icons.download_rounded), findsNothing);

    // Page counter starts hidden until the user swipes.
    AnimatedOpacity counterOpacity() => tester.widget<AnimatedOpacity>(
          find.ancestor(of: find.textContaining('/ 3'), matching: find.byType(AnimatedOpacity)),
        );
    expect(counterOpacity().opacity, 0);

    // Swiping horizontally reveals the counter and advances to page 2 / 3.
    await tester.drag(find.byType(PageView), const Offset(-520, 0));
    await tester.pump();
    expect(counterOpacity().opacity, greaterThan(0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    // After settling past the auto-hide delay, the counter fades back out.
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpAndSettle();
    expect(counterOpacity().opacity, 0);

    // Single tap on the picture closes the viewer directly.
    await tester.tap(find.byType(PageView));
    // Double-tap disambiguation timeout + route pop.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
  });

  testWidgets('ImageViewerPage swipes across mixed image and video media', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
    const media = [
      Media.image(''),
      Media.video(''),
      Media.image(''),
    ];
    await tester.pumpWidget(const MaterialApp(
      home: ImageViewerPage(
        images: media,
        heroTags: [null, null, null],
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Swipe from image 1 to video 2, then to image 3.
    await tester.drag(find.byType(PageView), const Offset(-520, 0));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('2 / 3'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-520, 0));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('3 / 3'), findsOneWidget);

    // Let auto-hide timer complete cleanly before teardown.
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('VideoSpeedBoostPill uses compact 12pt typography', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: VideoSpeedBoostPill())));
    final text = tester.widget<Text>(find.text('2× 倍速播放中'));
    expect(text.style?.fontSize, 12);
    final icon = tester.widget<Icon>(find.byIcon(Icons.fast_forward_rounded));
    expect(icon.size, 14);
  });
}
