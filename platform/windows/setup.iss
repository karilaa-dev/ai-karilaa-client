[Setup]
AppId=AI-KaRiLaA-Client
AppName=AI KaRiLaA
AppVersion={#Version}
DefaultDirName={localappdata}\Programs\AI KaRiLaA
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\logo.ico
SetupIconFile={#Icon}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
DisableProgramGroupPage=yes
OutputBaseFilename=ai-karilaa-windows-x64-setup
OutputDir={#Destination}

ShowLanguageDialog=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"

[CustomMessages]
en.Connect=Connect this computer
ru.Connect=Подключить этот компьютер
uk.Connect=Підключити цей комп’ютер

[Files]
Source: "{#Files}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\AI KaRiLaA"; Filename: "{app}\AI KaRiLaA.exe"; IconFilename: "{app}\logo.ico"

[Run]
Filename: "{app}\AI KaRiLaA.exe"; Parameters: "{language}"; Description: "{cm:Connect}"; Flags: nowait postinstall skipifsilent runasoriginaluser; Check: not IsUpdate
Filename: "{app}\AI KaRiLaA.exe"; Flags: nowait runasoriginaluser; Check: IsUpdate

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "AI KaRiLaA"; Flags: dontcreatekey uninsdeletevalue
Root: HKCU; Subkey: "Software\AI Karilaa"; Flags: uninsdeletekey

[Code]
function IsUpdate: Boolean;
begin
  Result := ExpandConstant('{param:UPDATE|0}') = '1';
end;
