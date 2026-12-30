[Setup]
AppId=AI-KaRiLaA-Client
AppName=AI KaRiLaA
AppVersion={#Version}
VersionInfoVersion={#Version}.0
AppSupportURL=https://github.com/karilaa-dev/ai-karilaa-client
AppUpdatesURL=https://github.com/karilaa-dev/ai-karilaa-client/releases/latest
DefaultDirName={localappdata}\Programs\AI KaRiLaA
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\logo.ico
SetupIconFile={#Files}\logo.ico
WizardImageFile=welcome.bmp
WizardSmallImageFile=header.bmp
Compression=lzma2/max
SolidCompression=yes
#if Ver >= EncodeVer(6, 6, 0)
WizardStyle=modern dynamic
WizardImageFileDynamicDark=welcome.bmp
WizardSmallImageFileDynamicDark=header.bmp
#else
WizardStyle=modern
#endif
DisableWelcomePage=no
DisableDirPage=auto
DisableFinishedPage=yes
DisableProgramGroupPage=yes
OutputBaseFilename=ai-karilaa-windows-x64-setup
OutputDir={#Destination}

ShowLanguageDialog=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"

[Messages]
en.WelcomeLabel1=Install AI KaRiLaA
en.WelcomeLabel2=This installs AI KaRiLaA {#Version} for your Windows account.%n%nThe app will open to check PowerShell and help you install Codex if needed. You choose which website to connect to and where to save your work.%n%nOnly connect to a site you trust. It can run commands and access files on this PC.
ru.WelcomeLabel1=Установка AI KaRiLaA
ru.WelcomeLabel2=AI KaRiLaA {#Version} будет установлена для вашей учётной записи Windows.%n%nПриложение откроется, проверит PowerShell и при необходимости поможет установить Codex. Вы выберете сайт и рабочую папку.%n%nПодключайтесь только к доверенному сайту. Он сможет выполнять команды и получать доступ к файлам на этом ПК.
uk.WelcomeLabel1=Встановлення AI KaRiLaA
uk.WelcomeLabel2=AI KaRiLaA {#Version} буде встановлено для вашого облікового запису Windows.%n%nЗастосунок відкриється, перевірить PowerShell і за потреби допоможе встановити Codex. Ви виберете сайт і робочу папку.%n%nПідключайтеся лише до сайту, якому довіряєте. Він зможе виконувати команди й отримувати доступ до файлів на цьому ПК.

[Files]
Source: "{#Files}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\AI KaRiLaA"; Filename: "{app}\AI KaRiLaA.exe"; IconFilename: "{app}\logo.ico"

[Run]
Filename: "{app}\AI KaRiLaA.exe"; Parameters: "{language}"; Flags: nowait skipifsilent runasoriginaluser; Check: not IsUpdate
Filename: "{app}\AI KaRiLaA.exe"; Flags: nowait runasoriginaluser; Check: IsUpdate

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "AI KaRiLaA"; Flags: dontcreatekey uninsdeletevalue
Root: HKCU; Subkey: "Software\AI Karilaa"; Flags: uninsdeletekey

[Code]
procedure InitializeWizard;
begin
  { Leave a margin around the logo and use the whole row for the folder instructions. }
  with WizardForm do begin
    WizardSmallBitmapImage.SetBounds(WizardSmallBitmapImage.Left + ScaleX(6),
      WizardSmallBitmapImage.Top + ScaleY(8), ScaleX(40), ScaleY(40));
    SelectDirBitmapImage.Visible := False;
    SelectDirLabel.Left := DirEdit.Left;
    SelectDirLabel.Width := DirBrowseButton.Left + DirBrowseButton.Width - DirEdit.Left;
  end;
end;

function IsUpdate: Boolean;
begin
  Result := ExpandConstant('{param:UPDATE|0}') = '1';
end;
