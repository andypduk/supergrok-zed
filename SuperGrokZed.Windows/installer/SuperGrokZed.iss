; SuperGrok for Zed — Inno Setup installer script
; Build on Windows after publishing the .NET app and bundling the connector:
;   iscc installer\SuperGrokZed.iss
;
; Expected layout before compile:
;   publish\SuperGrok for Zed.exe (+ deps)
;   publish\Resources\connector\...

#define MyAppName "SuperGrok for Zed"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "Andy Dennis"
#define MyAppURL "https://github.com/andypduk/supergrok-zed"
#define MyAppExeName "SuperGrok for Zed.exe"

[Setup]
AppId={{A7C3E9F1-5B2D-4E8A-9C1F-6D4B8A2E0F73}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE
OutputDir=..\artifacts
OutputBaseFilename=SuperGrok-for-Zed-{#MyAppVersion}-windows-x64-setup
SetupIconFile=..\src\SuperGrokZed.Windows\Assets\app.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "autostart"; Description: "Start SuperGrok for Zed when I sign in to Windows"; GroupDescription: "Startup:"; Flags: unchecked

[Files]
Source: "..\publish\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon
Name: "{userstartup}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: autostart

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
function InitializeUninstall(): Boolean;
var
  ResultCode: Integer;
begin
  { Best-effort: stop connector task before removing files }
  Exec('schtasks.exe', '/End /TN SuperGrokZedConnector', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('schtasks.exe', '/Delete /TN SuperGrokZedConnector /F', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := True;
end;
