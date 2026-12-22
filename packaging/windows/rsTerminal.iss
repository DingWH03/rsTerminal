#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\flutter\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif
#ifndef IconFile
  #define IconFile "..\..\flutter\windows\runner\resources\app_icon.ico"
#endif

#define AppName "RsTerminal"
#define AppExeName "rsterm.exe"

[Setup]
AppId={{B4D7A6B2-7D5D-4A8E-9B4A-1C2F3E4D5A6B}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=DingVero
AppPublisherURL=https://github.com/DingWH03/rsterm
DefaultDirName={autopf}\RsTerminal
DefaultGroupName=RsTerminal
DisableProgramGroupPage=yes
OutputDir={#OutputDir}
OutputBaseFilename=rsTerminal_{#AppVersion}_windows-x64-setup
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\{#AppExeName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=dialog commandline
SetupLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\RsTerminal"; Filename: "{app}\{#AppExeName}"
Name: "{autoprograms}\RsTerminal Editor"; Filename: "{app}\rsTerminalEditor.exe"; Parameters: "--editor"
Name: "{autoprograms}\Uninstall RsTerminal"; Filename: "{uninstallexe}"
Name: "{autodesktop}\RsTerminal"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,RsTerminal}"; Flags: nowait postinstall skipifsilent
