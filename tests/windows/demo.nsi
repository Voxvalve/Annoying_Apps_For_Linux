Unicode true
Name "Demo Notes"
OutFile "Demo-Notes-Setup-2.5.0-x64.exe"
InstallDir "$PROGRAMFILES64\Demo Notes"
RequestExecutionLevel admin
Icon "demo.ico"
VIProductVersion "2.5.0.0"
VIAddVersionKey "ProductName" "Demo Notes Setup"
VIAddVersionKey "CompanyName" "Demo Ltd"
VIAddVersionKey "FileDescription" "Demo Notes Installer"
VIAddVersionKey "FileVersion" "2.5.0"
VIAddVersionKey "LegalCopyright" "x"
Page directory
Page instfiles
Section
  SetOutPath $INSTDIR
  File DemoNotes.exe
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateDirectory "$SMPROGRAMS\Demo Notes"
  CreateShortcut "$SMPROGRAMS\Demo Notes\Demo Notes.lnk" "$INSTDIR\DemoNotes.exe" '--profile "My Files" -x' "$INSTDIR\DemoNotes.exe" 0
  CreateShortcut "$SMPROGRAMS\Demo Notes\Uninstall Demo Notes.lnk" "$INSTDIR\uninstall.exe"
  CreateShortcut "$DESKTOP\Demo Notes.lnk" "$INSTDIR\DemoNotes.exe" '--profile "My Files" -x'
  WriteRegStr HKCR "demonotes" "" "URL:Demo Notes"
  WriteRegStr HKCR "demonotes" "URL Protocol" ""
  WriteRegStr HKCR "demonotes\shell\open\command" "" '"$INSTDIR\DemoNotes.exe" --url "%1"'
SectionEnd
Section "Uninstall"
SectionEnd
