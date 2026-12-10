import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('menwaal branding is consistent across installable clients', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final web = File('web/index.html').readAsStringSync();
    final pwa = File('web/manifest.json').readAsStringSync();
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();

    expect(pubspec, contains('name: menwaal'));
    expect(pubspec, contains('assets/icon/menwaal.png'));
    expect(File('assets/icon/menwaal.png').existsSync(), isTrue);
    expect(manifest, contains('android:label="menwaal"'));
    expect(web, contains('<title>menwaal</title>'));
    expect(pwa, contains('"name": "menwaal"'));
    expect(pwa, contains('"short_name": "menwaal"'));
    // Release metadata must identify the separate menwaal install.
    expect(gradle, contains('applicationId = "ir.mhdolatabadi.menwaal"'));
  });
}
