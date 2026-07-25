#ifndef MyAppVersion
  #define MyAppVersion "0.1.0"
#endif

#ifndef MyAppBuild
  #define MyAppBuild "1"
#endif

#define MyAppName "Ninety Nine Seller"
#define MyAppPublisher "Ninety Nine"
#define MyAppExeName "ninety_nine_seller_mvp.exe"
#define MyAppFullVersion MyAppVersion + "." + MyAppBuild

[Setup]
AppId={{88EA9F88-7539-4A78-B937-385B878A37CB}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\NinetyNineSeller
DefaultGroupName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
CloseApplications=yes
RestartApplications=no
DisableProgramGroupPage=yes
OutputDir=dist\installer
OutputBaseFilename=NinetyNineSellerSetup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern dynamic
VersionInfoVersion={#MyAppFullVersion}
VersionInfoProductVersion={#MyAppVersion}
VersionInfoProductName={#MyAppName}
VersionInfoCompany={#MyAppPublisher}
SetupLogging=yes
#ifdef MySignTool
SignTool={#MySignTool}
SignedUninstaller=yes
#endif

[Languages]
Name: "korean"; MessagesFile: "compiler:Languages\Korean.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent
