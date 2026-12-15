; The ClipLink installer (Inno Setup 6). Built by ..\publish.ps1:
;   ISCC.exe /DAppVersion=2.4.2 /DSourceDir=<published app folder> /DOutputDir=<folder> ClipLink.iss
;
; Per-user by default (no administrator prompt, installs under
; %LOCALAPPDATA%\Programs\ClipLink); the setup offers "all users" too.
; Settings, pairings and history live in %APPDATA% / %LOCALAPPDATA%. An
; update (installing over the top) keeps them; uninstalling removes them, with
; everything else ClipLink made for the user (ClipLink.exe --purge, see
; [UninstallRun]).
;
; ClipLink's own updater (Settings > Updates) runs the setup like this:
;   ClipLink-Setup-<ver>.exe /SILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1
; so the file name has to stay ClipLink-Setup-<version>.exe (OutputBaseFilename
; below), and AppId must never change. /RELAUNCH=1 is this script's own switch
; (see RelaunchRequested).

#ifndef AppVersion
  #define AppVersion "2.4.2"
#endif
#ifndef SourceDir
  #error SourceDir (the published app folder) is required
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
; Never change: it's how updates find the installed copy.
AppId={{3F6A9B1C-7D24-4E85-A0C3-5B2E9D7F4A16}
AppName=ClipLink
AppVersion={#AppVersion}
AppPublisher=ClipLink
AppPublisherURL=https://github.com/Colour1205/ClipLink
DefaultDirName={autopf}\ClipLink
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=ClipLink-Setup-{#AppVersion}
SetupIconFile=..\ClipLink.ico
UninstallDisplayIcon={app}\ClipLink.exe
UninstallDisplayName=ClipLink
WizardStyle=modern
Compression=lzma2/ultra64
SolidCompression=yes
; ClipLink lives in the tray and doesn't answer a close request: it is asked
; to quit by hand (--quit, see [Code]).
CloseApplications=no

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; Flags: unchecked

; [Files] only copies over what was installed before, so a file a newer build
; stopped shipping stayed in {app} for good. Those are deleted first (before
; [Files] runs); one this build still ships - the debugger runtime file,
; renamed with every .NET update - is put back right after.
[InstallDelete]
; Win2D, no longer used.
Type: files; Name: "{app}\Microsoft.Graphics.Canvas*.dll"
; Every .NET update's own copy of this file stayed next to the new one.
Type: files; Name: "{app}\mscordaccore_amd64_amd64_*.dll"
; WinForms and the rest of the Windows desktop framework, which ClipLink no
; longer uses (the clipboard is read and written with Win32 itself).
Type: files; Name: "{app}\System.Windows.Forms*.dll"
Type: files; Name: "{app}\Accessibility.dll"
Type: files; Name: "{app}\Microsoft.VisualBasic.Forms.dll"
Type: files; Name: "{app}\Microsoft.Win32.Registry.AccessControl.dll"
Type: files; Name: "{app}\System.CodeDom.dll"
Type: files; Name: "{app}\System.Configuration.ConfigurationManager.dll"
Type: files; Name: "{app}\System.Design.dll"
Type: files; Name: "{app}\System.Diagnostics.EventLog.dll"
Type: files; Name: "{app}\System.Diagnostics.EventLog.Messages.dll"
Type: files; Name: "{app}\System.Diagnostics.PerformanceCounter.dll"
Type: files; Name: "{app}\System.DirectoryServices.dll"
Type: files; Name: "{app}\System.Drawing.Design.dll"
Type: files; Name: "{app}\System.Formats.Nrbf.dll"
Type: files; Name: "{app}\System.IO.Packaging.dll"
Type: files; Name: "{app}\System.Resources.Extensions.dll"
Type: files; Name: "{app}\System.Security.Cryptography.Pkcs.dll"
Type: files; Name: "{app}\System.Security.Cryptography.Xml.dll"
Type: files; Name: "{app}\System.Security.Permissions.dll"
Type: files; Name: "{app}\System.Windows.Extensions.dll"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\ClipLink"; Filename: "{app}\ClipLink.exe"
Name: "{autodesktop}\ClipLink"; Filename: "{app}\ClipLink.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ClipLink.exe"; Description: "Start ClipLink"; Flags: nowait postinstall skipifsilent
; An update started from inside ClipLink (Settings > Updates) runs this setup
; silently with /RELAUNCH=1 and wants ClipLink back afterwards. postinstall is
; what makes it run as the user who started Setup, not as the administrator
; of an all-users install (runasoriginaluser says so too); skipifnotsilent
; leaves the wizard's own "Start ClipLink" checkbox as the only one there.
Filename: "{app}\ClipLink.exe"; Description: "Start ClipLink"; Flags: nowait postinstall skipifnotsilent runasoriginaluser; Check: RelaunchRequested

[UninstallRun]
; Removes everything ClipLink made for this user: "Share to ClipLink", the
; notification and tray registrations, its folders in %APPDATA%,
; %LOCALAPPDATA% and %TEMP% - all of them, nothing kept. A copy still running
; from {app} (a test copy too) is ended first. Only the uninstaller
; runs this section; an update installs over the top and never does.
Filename: "{app}\ClipLink.exe"; Parameters: "--purge"; Flags: runhidden waituntilterminated; RunOnceId: "Purge"

[Code]
// Asks a running ClipLink to quit and gives it a moment to let go of its
// files: they can't be replaced or removed while it runs.
procedure QuitRunningClipLink;
var
  Exe: String;
  ResultCode: Integer;
begin
  Exe := ExpandConstant('{app}\ClipLink.exe');
  if FileExists(Exe) then
  begin
    Exec(Exe, '--quit', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
    Sleep(1500);
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  QuitRunningClipLink;
  Result := '';
end;

// ClipLink's updater runs this setup with /RELAUNCH=1 (and /SILENT): the
// ClipLink it asked to quit above is started again at the end. Without it,
// a silent install leaves ClipLink stopped, as before.
function RelaunchRequested: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;

// "Start ClipLink when I sign in" (Settings) is a Run entry the app made. It's
// only removed when it starts this installed copy: it may well point at another
// ClipLink.exe (a build run from a folder), which isn't ours to switch off.
procedure RemoveSignInEntry;
var
  Command: String;
begin
  if RegQueryStringValue(HKEY_CURRENT_USER, 'Software\Microsoft\Windows\CurrentVersion\Run', 'ClipLink', Command) then
    if Pos(Lowercase(ExpandConstant('{app}\ClipLink.exe')), Lowercase(Command)) > 0 then
      RegDeleteValue(HKEY_CURRENT_USER, 'Software\Microsoft\Windows\CurrentVersion\Run', 'ClipLink');
end;

// Windows Firewall rules for ClipLink.exe, made when the user answered
// Windows' own prompt. Removing them takes an administrator, so it's done
// only when this uninstaller already runs as one (an all-users install):
// no prompt is added for it. Only rules for this exact program path go.
procedure RemoveFirewallRules;
var
  ResultCode: Integer;
begin
  if IsAdmin then
    Exec(ExpandConstant('{sys}\netsh.exe'),
      'advfirewall firewall delete rule name=all program="' + ExpandConstant('{app}\ClipLink.exe') + '"',
      '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure CurrentUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    QuitRunningClipLink;
  if CurUninstallStep = usPostUninstall then
  begin
    // (ClipLink.exe --purge removed it already; this is in case it couldn't run.)
    RemoveSignInEntry;
    RemoveFirewallRules;
  end;
end;
