; Inno Setup script for the Windows installers of Fiveam (x64 and ARM64).
; Build:  ISCC.exe /DAppVersion=1.2.3 /DOutputDir=<folder> [/DArch=arm64] windows\installer.iss
; It packs build\windows\<Arch>\runner\Release (run flutter build windows first).
; Arch is x64 (default) or arm64. Needs Inno Setup 6.3 or later (x64compatible).

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef Arch
  #define Arch "x64"
#endif
#if Arch != "x64" && Arch != "arm64"
  #error Arch must be x64 or arm64
#endif
#ifndef OutputDir
  #define OutputDir "..\releases\windows-" + Arch
#endif

[Setup]
; Never change AppId: Windows uses it to find the installed app on update.
AppId={{C506DFA3-945C-47A4-8422-CE92CC61E302}
AppName=Fiveam
AppVersion={#AppVersion}
VersionInfoVersion={#AppVersion}.0
AppPublisher=Fiveam
DefaultDirName={autopf}\Fiveam
DefaultGroupName=Fiveam
DisableProgramGroupPage=yes
; Per-user install: no administrator rights needed.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
; Both builds share AppId: installing one replaces the other.
#if Arch == "arm64"
; Windows on ARM64 only (native build).
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
; x64 Windows, and Windows on ARM64 (x64 emulation).
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
OutputDir={#OutputDir}
OutputBaseFilename=Fiveam-v{#AppVersion}-windows-{#Arch}-setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\fiveam.exe
UninstallDisplayName=Fiveam
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; A running Fiveam is closed for the update and not started again by force.
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
#if FileExists(CompilerPath + "Languages\Ukrainian.isl")
Name: "ukrainian"; MessagesFile: "compiler:Languages\Ukrainian.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\build\windows\{#Arch}\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Fiveam"; Filename: "{app}\fiveam.exe"
Name: "{autodesktop}\Fiveam"; Filename: "{app}\fiveam.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\fiveam.exe"; Description: "{cm:LaunchProgram,Fiveam}"; Flags: nowait postinstall skipifsilent
