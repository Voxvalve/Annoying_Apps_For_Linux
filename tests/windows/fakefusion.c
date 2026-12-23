/* Stands in for Autodesk's installer and Microsoft's WebView2 installer in the tests. */
#include <windows.h>
#include <string.h>
static void copy(const char *dir, const char *name) {
    char path[MAX_PATH], cur[MAX_PATH] = "C:", part[MAX_PATH], *p, self[MAX_PATH];
    lstrcpynA(part, dir, sizeof part);
    for (p = strtok(part, "\\"); p; p = strtok(NULL, "\\")) if (strcmp(p, "C:")) { lstrcatA(cur, "\\"); lstrcatA(cur, p); CreateDirectoryA(cur, NULL); }
    GetModuleFileNameA(NULL, self, sizeof self); lstrcpyA(strrchr(self, '\\') + 1, "payload.exe");
    wsprintfA(path, "%s\\%s", dir, name); CopyFileA(self, path, FALSE);
}
int WINAPI WinMain(HINSTANCE i, HINSTANCE q, LPSTR cmd, int show) {
    char self[MAX_PATH]; GetModuleFileNameA(NULL, self, sizeof self);
    if (strstr(self, "WebView2")) { copy("C:\\Program Files (x86)\\Microsoft\\EdgeWebView\\Application\\143.0", "msedgewebview2.exe"); return 0; }
    if (!strstr(cmd, "--quiet")) return 9;
    copy("C:\\Program Files\\Autodesk\\webdeploy\\production\\abc123", "Fusion360.exe");
    copy("C:\\Program Files\\Autodesk\\webdeploy\\production\\abc123", "AdskIdentityManager.exe");
    Sleep(600000);      /* the real one also stays open after it's done */
    return 0;
}
