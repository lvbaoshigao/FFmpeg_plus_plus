; ============================================================
; FFmpeg++ v6.0.0-beta3 Inno Setup Installer Script
; Version declarations updated: 2026-12-03
; ============================================================
; 使用方法:
;   1. 使用根 CMake install 和 windeployqt 生成 Qt staging 前缀
;   2. iscc /DSourceRoot=C:\path\to\staging setup.iss（保留 bin/ 及插件子目录）
;   2. Inno Setup Compiler → File → Open → 选此文件 → Build → Compile
;   3. 或命令行: iscc setup.iss
;   4. 输出: dist\FFmpeg++_v6.0.0-beta3_setup.exe
; ============================================================

#define MyAppName "FFmpeg++"
#ifndef MyAppVersion
#define MyAppVersion "6.0.0-beta3"
#endif
; 纯数字版本号（Windows 版本资源要求 x.x.x.x，不能包含 beta 等字符）。
; 从 MyAppVersion 派生（单一版本源）：去掉 '-' 之后的预发布后缀，再补第四段 0：
;   6.0.0-beta3 → 6.0.0.0；6.1.0 → 6.1.0.0。
; 注意 MyAppVersion 须保持 x.y.z[-tag] 三段数字形式，否则派生值非法。
#define _MyAppVersionPrePos Pos('-', MyAppVersion)
#define _MyAppVersionBase (_MyAppVersionPrePos = 0 ? MyAppVersion : Copy(MyAppVersion, 1, _MyAppVersionPrePos - 1))
#define MyAppVersionNumeric (_MyAppVersionBase + '.0')
#define MyAppPublisher "氯堡拾稿"
#define MyAppURL "https://blog-clstone.netlify.app/"
#define MyAppGitHub "https://github.com/lvbaoshigao/FFmpeg_plus_plus"
#define MyAppExeName "ffmpegpp_qt.exe"

; 完整 Qt install 前缀，可由 /DSourceRoot=... 指定。
#ifndef SourceRoot
#define SourceRoot "..\artifacts\qt-resume\continue-08701f64\integration\desktop-windows"
#endif

[Setup]
AppId={{E4EA3A3E-0CC0-48D2-B685-9ADCDEE7EB40}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppGitHub}
AppUpdatesURL={#MyAppGitHub}
VersionInfoVersion={#MyAppVersionNumeric}
VersionInfoDescription={#MyAppName} Installer
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersionNumeric}
DefaultDirName={autopf}\{#MyAppName}
UninstallDisplayName={#MyAppName} {#MyAppVersion}
UninstallDisplayIcon={app}\bin\{#MyAppExeName}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
ChangesAssociations=yes
DisableProgramGroupPage=yes
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\dist
OutputBaseFilename=ffmpegplusplus_{#MyAppVersion}_windows_setup
SetupIconFile=app_icon.ico
SolidCompression=yes
#if Ver >= 0x06060000
WizardStyle=modern dynamic windows11
#else
; GitHub runner images may still provide Inno Setup 6.5.x.
WizardStyle=modern
#endif
Compression=lzma2/max
InternalCompressLevel=max

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "chinesetraditional"; MessagesFile: "compiler:Languages\ChineseTraditional.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; 递归保留 Qt DLL、platforms/imageformats 等插件和后端运行库的安装相对路径。
Source: "{#SourceRoot}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}";                            Filename: "{app}\bin\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}";                             Filename: "{app}\bin\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\bin\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Registry]
Root: HKA; Subkey: "Software\Classes\.ffmpegpp\OpenWithProgids";  ValueType: string; ValueName: "FFmpegppFile"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\FFmpegppFile";               ValueType: string; ValueName: ""; ValueData: "FFmpeg++ 项目文件"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\FFmpegppFile\DefaultIcon";   ValueType: string; ValueName: ""; ValueData: "{app}\bin\{#MyAppExeName},0"
Root: HKA; Subkey: "Software\Classes\FFmpegppFile\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\{#MyAppExeName}"" ""%1"""

[Code]
function InitializeSetup: Boolean;
begin
  Result := True;
  if CheckForMutexes('{#MyAppExeName}') then
  begin
    if MsgBox('{#MyAppName} 正在运行，请先关闭再继续安装。' + #13#10 +
              '{#MyAppName} is running, please close it first.',
              mbError, MB_OKCANCEL) = IDCANCEL then
      Result := False;
  end;
end;

function InitializeUninstall: Boolean;
begin
  Result := True;
  if CheckForMutexes('{#MyAppExeName}') then
  begin
    if MsgBox('{#MyAppName} 正在运行，请先关闭再卸载。' + #13#10 +
              '{#MyAppName} is running, please close it first.',
              mbError, MB_OKCANCEL) = IDCANCEL then
      Result := False;
  end;
end;
