import '../services/app_update_service.dart';

abstract final class AppConfig {
  static const String appName = '밴드용 판매기';
  static const String displayName = '밴드용 판매기';
  static const String executableName = 'ninety_nine_seller_mvp.exe';
  static const String installerFileName = 'NinetyNineSellerSetup.exe';
  static const String installDirectoryName = 'NinetyNineSeller';
  static const String localDataDirectoryName = 'NinetyNineSeller/data';
  static const String logDirectoryName = 'NinetyNineSeller/logs';

  static const String versionName = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '0.3.5',
  );
  static const int buildNumber = int.fromEnvironment(
    'APP_BUILD',
    defaultValue: 20,
  );

  static AppUpdateService createUpdateService() =>
      const AppUpdateService(appVersion: versionName, appBuild: buildNumber);

  static String get displayVersion => '$versionName+$buildNumber';
}
