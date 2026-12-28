Unicode true
RequestExecutionLevel user
Name "qDraw"
OutFile "${OUTPUT}"
Icon "..\assets\qdraw.ico"
UninstallIcon "..\assets\qdraw.ico"
InstallDir "$LOCALAPPDATA\Programs\qDraw"
SetCompressor /SOLID lzma
SetCompressorDictSize 4
AutoCloseWindow true
ShowInstDetails nevershow
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\qDraw"

!macro CheckClosed
  System::Call 'kernel32::OpenEventW(i 0x100000, i 0, w "Local\qDraw.Running") p.r0'
  ${If} $0 != 0
    System::Call 'kernel32::CloseHandle(p r0)'
    MessageBox MB_OK|MB_ICONEXCLAMATION "Close qDraw first." /SD IDOK
    Abort
  ${EndIf}
!macroend

!include LogicLib.nsh

!macro RemovePayload folder
  Delete "$INSTDIR\${folder}\qdraw.exe"
  Delete "$INSTDIR\${folder}\board.exe"
  Delete "$INSTDIR\${folder}\*.dll"
  RMDir /r "$INSTDIR\${folder}\online\qdraw-online"
  RMDir "$INSTDIR\${folder}\online"
  Delete "$INSTDIR\${folder}\LICENSE"
  Delete "$INSTDIR\${folder}\licenses\*.txt"
  RMDir "$INSTDIR\${folder}\licenses"
  RMDir "$INSTDIR\${folder}"
!macroend

Section
  !insertmacro CheckClosed
  !insertmacro RemovePayload staging
  SetOutPath "$INSTDIR\staging"
  File /r "${PAYLOAD}\*"
  SetOutPath "$INSTDIR"
  ClearErrors
  IfFileExists "$INSTDIR\app\*.*" 0 +2
    Rename "$INSTDIR\app" "$INSTDIR\previous"
  IfErrors failed
  Rename "$INSTDIR\staging" "$INSTDIR\app"
  IfErrors 0 installed
  Rename "$INSTDIR\previous" "$INSTDIR\app"
  failed:
    Abort "Cannot replace qDraw. Close it and retry."
  installed:
  !insertmacro RemovePayload previous
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\qDraw.lnk" "$INSTDIR\app\qdraw.exe"
  WriteRegStr HKCU "${KEY}" DisplayName "qDraw"
  WriteRegStr HKCU "${KEY}" DisplayVersion "${VERSION}"
  WriteRegStr HKCU "${KEY}" DisplayIcon "$INSTDIR\app\qdraw.exe"
  WriteRegStr HKCU "${KEY}" UninstallString '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${KEY}" NoModify 1
  WriteRegDWORD HKCU "${KEY}" NoRepair 1
  IfSilent +2
    Exec '"$INSTDIR\app\qdraw.exe"'
SectionEnd

Section "Uninstall"
  !insertmacro CheckClosed
  Delete "$SMPROGRAMS\qDraw.lnk"
  DeleteRegKey HKCU "${KEY}"
  !insertmacro RemovePayload app
  !insertmacro RemovePayload staging
  !insertmacro RemovePayload previous
  Delete "$INSTDIR\update.exe"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
