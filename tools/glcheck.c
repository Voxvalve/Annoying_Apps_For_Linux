/* Prints which graphics driver OpenGL programs get in a Wine prefix. */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>
int main(void)
{
    WNDCLASSA c = {0};
    PIXELFORMATDESCRIPTOR p = {sizeof(p), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER, PFD_TYPE_RGBA, 24};
    HWND w; HDC d; HGLRC g;
    c.lpfnWndProc = DefWindowProcA; c.hInstance = GetModuleHandleA(NULL); c.lpszClassName = "glcheck"; c.style = CS_OWNDC;
    RegisterClassA(&c);
    w = CreateWindowA("glcheck", "", WS_POPUP, 0, 0, 16, 16, 0, 0, c.hInstance, 0);   /* never shown */
    d = GetDC(w);
    if (!SetPixelFormat(d, ChoosePixelFormat(d, &p), &p) || !(g = wglCreateContext(d)) || !wglMakeCurrent(d, g)) { printf("failed\n"); return 1; }
    printf("%s | OpenGL %s\n", (const char *)glGetString(GL_RENDERER), (const char *)glGetString(GL_VERSION));
    wglMakeCurrent(NULL, NULL); wglDeleteContext(g);
    return 0;
}
