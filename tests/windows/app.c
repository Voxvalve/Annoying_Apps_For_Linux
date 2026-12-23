#include <windows.h>
#include <stdio.h>
/* A small window that writes its arguments to a file: stands in for an installed program. */
LRESULT CALLBACK wp(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_PAINT) { PAINTSTRUCT p; HDC d = BeginPaint(h, &p); TextOutA(d, 20, 20, "Hello from Demo Notes", 21); EndPaint(h, &p); return 0; }
    if (m == WM_DESTROY) { PostQuitMessage(0); return 0; }
    return DefWindowProcA(h, m, w, l);
}
int WINAPI WinMain(HINSTANCE i, HINSTANCE q, LPSTR cmd, int show) {
    char dir[MAX_PATH]; GetCurrentDirectoryA(sizeof dir, dir);
    FILE *f = fopen("C:\\demo-args.txt", "a"); if (f) { fprintf(f, "[%s] in %s\n", cmd, dir); fclose(f); }
    if (strstr(cmd, "://")) return 0;
    if (strstr(cmd, "--fail")) return 3;
    WNDCLASSA c = {0}; c.lpfnWndProc = wp; c.hInstance = i; c.lpszClassName = "Demo"; c.hbrBackground = (HBRUSH)(COLOR_WINDOW+1); c.hIcon = LoadIconA(i, MAKEINTRESOURCEA(1));
    RegisterClassA(&c);
    CreateWindowA("Demo", "Demo Notes", WS_OVERLAPPEDWINDOW|WS_VISIBLE, 100, 100, 420, 200, 0, 0, i, 0);
    MSG m; while (GetMessageA(&m, 0, 0, 0) > 0) { TranslateMessage(&m); DispatchMessageA(&m); }
    return 0;
}
