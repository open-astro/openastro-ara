; The Windows installer of the app (#2398). build.ps1 calls Inno Setup 6 with this file and
; gives it: Bundle, Runtime, WebView2, Out (folders and a file), Version, Arch (x64 or arm64)
; and, for a signed installer, Sign.
;
; It installs for one person, so it needs no admin rights. It never touches the folder with the
; settings: Windows names that one after CompanyName and ProductName in windows/runner/Runner.rc.

#define Exe "openastroara.exe"
; Windows accepts only numbers in the version of a file.
#define Numbers Pos("-", Version) > 0 ? Copy(Version, 1, Pos("-", Version) - 1) : Version

[Setup]
; Never change AppId: it is how a new version finds the old one. Both kinds have the same, so
; that one replaces the other.
AppId={{6F0D6C0B-3E0B-4B55-9C5E-2B1E3A7D2398}
AppName=OpenAstro Ara
AppVersion={#Version}
AppVerName=OpenAstro Ara {#Version}
AppPublisher=OpenAstro
AppPublisherURL=https://github.com/open-astro/openastro-ara
VersionInfoVersion={#Numbers}
PrivilegesRequired=lowest
DefaultDirName={autopf}\OpenAstro Ara
DisableProgramGroupPage=yes
; Always the same folder: [InstallDelete] below would also take the files of a person from it.
DisableDirPage=yes
MinVersion=10.0
#if Arch == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
SetupIconFile=..\..\..\client\openastroara_client\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#Exe}
WizardStyle=modern
SolidCompression=yes
OutputDir={#Out}
OutputBaseFilename=openastroara-client-{#Version}-windows-{#Arch}-setup
; The one place for a signature: it covers the app, the installer and the uninstaller.
#ifdef Sign
SignTool=ara
  #define SignFlag "signonce"
#else
  #define SignFlag ""
#endif

[InstallDelete]
; A file that the new version no longer has must not stay.
Type: filesandordirs; Name: "{app}\data"
Type: files; Name: "{app}\*.dll"

[Files]
; First, because [Code] takes it out by itself: with SolidCompression the files before it come out too.
Source: "{#WebView2}"; Flags: dontcopy noencryption
Source: "{#Bundle}\{#Exe}"; DestDir: "{app}"; Flags: ignoreversion {#SignFlag}
Source: "{#Bundle}\*"; Excludes: "\{#Exe},*.pdb,*.lib,*.exp"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
Source: "{#Runtime}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\..\client\openastroara_client\LICENSE"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\..\..\NOTICE.md"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\..\..\3rd-party-licenses.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\copyright"; DestDir: "{app}\licenses"; DestName: "copyright.txt"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\OpenAstro Ara"; Filename: "{app}\{#Exe}"

[Run]
Filename: "{app}\{#Exe}"; Description: "{cm:LaunchProgram,OpenAstro Ara}"; Flags: nowait postinstall skipifsilent

[Code]
const
  // Microsoft's own id of the WebView2 runtime:
  // https://learn.microsoft.com/microsoft-edge/webview2/concepts/distribution
  Client = 'Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';

function Has(Root: Integer; Key: String): Boolean;
var
  Version: String;
begin
  Result := RegQueryStringValue(Root, Key, 'pv', Version) and (Version <> '') and (Version <> '0.0.0.0');
end;

function HasWebView2: Boolean;
begin
  Result := Has(HKLM32, 'SOFTWARE\' + Client) or Has(HKCU, 'Software\' + Client);
end;

// Microsoft's installer gets the runtime from the internet. Without it only the sky map is
// missing, so a failure does not stop the installation of the app.
procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
begin
  if (CurStep <> ssPostInstall) or HasWebView2 then
    exit;
  Log('WebView2 is missing: starting its installer');
  WizardForm.StatusLabel.Caption := 'Installing Microsoft Edge WebView2 for the sky map...';
  ExtractTemporaryFile('webview2.exe');
  if not Exec(ExpandConstant('{tmp}\webview2.exe'), '/silent /install', '', SW_HIDE, ewWaitUntilTerminated, Code) then
    Log('The installer of WebView2 did not start: ' + SysErrorMessage(Code))
  else
    Log('The installer of WebView2 ended with ' + IntToStr(Code));
  if not HasWebView2 then
    SuppressibleMsgBox('Ara is installed, but Microsoft Edge WebView2 is not. The sky map needs it.' + #13#10#13#10 +
      'Connect this computer to the internet and run this installer again.', mbInformation, MB_OK, IDOK);
end;
