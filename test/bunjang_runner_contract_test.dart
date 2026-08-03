import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('browser runner restores and refreshes the mobile login session', () {
    final source = File('tool/bunjang_rpa/runner.mjs').readAsStringSync();
    final captureStart = source.indexOf('async function captureSession');
    final captureEnd = source.indexOf(
      'async function isMobileLoginConfirmed',
      captureStart,
    );
    final captureSource = source.substring(captureStart, captureEnd);
    final mobileLogin = captureSource.indexOf(
      'await page.goto(command.loginUrl',
    );

    expect(captureStart, greaterThanOrEqualTo(0));
    expect(captureEnd, greaterThan(captureStart));
    expect(mobileLogin, greaterThanOrEqualTo(0));
    expect(captureSource, isNot(contains('page.goto(command.targetUrl')));
    expect(
      captureSource,
      contains('browser.newContext(contextOptions(command.storageState))'),
    );
    expect(
      captureSource,
      contains('await completeStorageState(context, page)'),
    );
    expect(captureSource, contains('restoreSessionStorage'));
    expect(captureSource, contains('command.mobileHomeUrl'));
    expect(source, contains('chromium.launchPersistentContext'));
    expect(source, contains('command.userDataDir'));
    expect(source, contains('profileBacked'));
    expect(captureSource, contains('sellerAccess: null'));
    expect(source, contains("const mobileHost = 'm.bunjang.co.kr'"));
    expect(source, contains('validateMobileTarget(command.loginUrl)'));
    expect(source, contains('hasConfirmedBunjangSessionCookie(context)'));
    expect(source, contains("=== 'bun_session'"));
    expect(source, contains('...context.pages()'));
    expect(
      source.indexOf('hasConfirmedBunjangSessionCookie(context)'),
      lessThan(source.indexOf('url.hostname !== mobileHost')),
    );
    expect(source, contains('window.localStorage'));
    expect(source, contains('window.sessionStorage'));
    expect(source, contains('indexedDB: true'));
    expect(source, contains('closeBrowserWithin(3000)'));
  });
}
