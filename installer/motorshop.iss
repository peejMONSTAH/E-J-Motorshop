; Builds a single E&J MOTO CLINIC installer with the Windows runtime.
; Build the Flutter release first, then run installer/build-installer.ps1.
#define AppName "E&J MOTO CLINIC"
#define AppVersion "1.0.0"

[Setup]
AppId={{6F1B8C2E-4A57-4C1E-9B7D-2D5E8A3F1C90}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppName}
DefaultDirName={autopf}\EJ Moto Clinic
DefaultGroupName={#AppName}
OutputDir=..\..\outputs\ej-moto-clinic-installer
OutputBaseFilename=EJ-Moto-Clinic-Setup-1.0.0-x64
SetupIconFile=..\windows\runner\resources\app_icon.ico
VersionInfoDescription=E&J MOTO CLINIC POS Installer
MinVersion=10.0
PrivilegesRequired=admin
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\motorshop.exe
WizardStyle=modern
RestartApplications=no
CloseApplications=no
UninstallDisplayName={#AppName}

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Excludes: "*.pdb,*.sqlite,*.sqlite-*,*.log"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\build\installer\prerequisites\vc_redist.x64.exe"; Flags: dontcopy

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\motorshop.exe"; WorkingDir: "{app}"; IconFilename: "{app}\motorshop.exe"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\motorshop.exe"; WorkingDir: "{app}"; IconFilename: "{app}\motorshop.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\motorshop.exe"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ExitCode: Integer;
begin
  Result := '';
  ExtractTemporaryFile('vc_redist.x64.exe');
  WizardForm.StatusLabel.Caption := 'Preparing Microsoft Visual C++ runtime...';
  if not Exec(ExpandConstant('{tmp}\vc_redist.x64.exe'),
      '/install /quiet /norestart', '', SW_HIDE, ewWaitUntilTerminated, ExitCode) then
  begin
    Result := 'Could not start the Microsoft Visual C++ runtime installer.';
    Exit;
  end;
  { 1638 means a newer runtime is already installed. }
  if (ExitCode <> 0) and (ExitCode <> 3010) and (ExitCode <> 1638) then
    Result := Format('Microsoft Visual C++ runtime setup failed (code %d). Restart Windows and run setup again.', [ExitCode]);
  if ExitCode = 3010 then
    NeedsRestart := True;
end;
