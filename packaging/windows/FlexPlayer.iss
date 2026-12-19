; Windows installer for FlexPlayer (Inno Setup 6). Built by .github/workflows/build.yml:
;   ISCC /DAppVersion=1.6.0 /DSourceDir=...\Release /DOutputDir=...\dist FlexPlayer.iss
; Installs per user by default (no administrator prompt); "Install for all users"
; is offered in the first dialog.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif

[Setup]
AppId={{5B7E2C1A-8F3D-4C6B-9A2E-F1E0C7D4B9A3}
AppName=FlexPlayer
AppVersion={#AppVersion}
AppVerName=FlexPlayer {#AppVersion}
VersionInfoVersion={#AppVersion}
VersionInfoProductVersion={#AppVersion}
AppPublisher=FlexPlayer
DefaultDirName={autopf}\FlexPlayer
DefaultGroupName=FlexPlayer
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=FlexPlayer-v{#AppVersion}-windows-x64-setup
SetupIconFile=..\..\native\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\FlexPlayer.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ChangesAssociations=yes

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\FlexPlayer"; Filename: "{app}\FlexPlayer.exe"
Name: "{autodesktop}\FlexPlayer"; Filename: "{app}\FlexPlayer.exe"; Tasks: desktopicon

[Registry]
; Lists FlexPlayer under "Open with" for media files without taking over defaults.
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "FlexPlayer"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\DefaultIcon"; ValueType: string; ValueData: "{app}\FlexPlayer.exe,0"
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\shell\open\command"; ValueType: string; ValueData: """{app}\FlexPlayer.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".mkv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".mp4"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".avi"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".mov"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".webm"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".wmv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".m4v"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".ts"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".mp3"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\FlexPlayer.exe\SupportedTypes"; ValueType: string; ValueName: ".flac"; ValueData: ""

[Run]
Filename: "{app}\FlexPlayer.exe"; Description: "{cm:LaunchProgram,FlexPlayer}"; Flags: nowait postinstall skipifsilent
