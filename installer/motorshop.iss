; Inno Setup script — builds installer\Output\MotorshopSetup.exe
; Build the app first:  flutter build windows
#define AppName "Motorshop"
#define AppVersion "1.0.0"

[Setup]
AppId={{6F1B8C2E-4A57-4C1E-9B7D-2D5E8A3F1C90}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppName}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
OutputBaseFilename=MotorshopSetup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\motorshop.exe
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\motorshop.exe"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\motorshop.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\motorshop.exe"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent
