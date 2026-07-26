import '../services/app_update_service.dart';

abstract final class AppConfig {
  static const String appName = 'NinetyNineSeller';
  static const String displayName = 'Ninety Nine Seller';
  static const String executableName = 'ninety_nine_seller_mvp.exe';
  static const String installerFileName = 'NinetyNineSellerSetup.exe';
  static const String installDirectoryName = 'NinetyNineSeller';
  static const String localDataDirectoryName = 'NinetyNineSeller/data';
  static const String logDirectoryName = 'NinetyNineSeller/logs';

  static const String versionName = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '0.3.2',
  );
  static const int buildNumber = int.fromEnvironment(
    'APP_BUILD',
    defaultValue: 7,
  );

  static AppUpdateService createUpdateService() =>
      const AppUpdateService(appVersion: versionName, appBuild: buildNumber);

  static String get displayVersion => '$versionName+$buildNumber';
}
