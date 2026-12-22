// A stand-in game: one window of one colour, its key presses written to --log. `--size WxH` for a window, else full screen;
// `--ask before-map` asks for it in the X window's state before mapping it, as Wine does.
#include <SDL3/SDL.h>
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    const char *title = "Stand-in", *colour = "ff00ff", *log_path = NULL, *ask = NULL;
    int width = 0, height = 0;
    for (int i = 1; i + 1 < argc; i += 2) {
        if (!strcmp(argv[i], "--title")) title = argv[i + 1];
        else if (!strcmp(argv[i], "--colour")) colour = argv[i + 1];
        else if (!strcmp(argv[i], "--log")) log_path = argv[i + 1];
        else if (!strcmp(argv[i], "--size")) sscanf(argv[i + 1], "%dx%d", &width, &height);
        else if (!strcmp(argv[i], "--ask")) ask = argv[i + 1];
    }
    unsigned long rgb = strtoul(colour, NULL, 16);
    FILE *log = log_path ? fopen(log_path, "w") : stdout;
    SDL_SetAppMetadata(title, "1", "standin");
    // Accelerating the window surface recreates the X11 window, which drops the full screen asked at creation; Wayland has no other surface.
    const char *driver = SDL_getenv("SDL_VIDEO_DRIVER");
    if (driver && !SDL_strcmp(driver, "x11")) SDL_SetHint(SDL_HINT_FRAMEBUFFER_ACCELERATION, "0");
    if (!SDL_Init(SDL_INIT_VIDEO)) return fprintf(stderr, "%s\n", SDL_GetError()), 1;
    SDL_Window *window = SDL_CreateWindow(title, width ? width : 1280, height ? height : 720, ask ? SDL_WINDOW_HIDDEN : width ? SDL_WINDOW_BORDERLESS : SDL_WINDOW_FULLSCREEN);
    SDL_Renderer *renderer = window ? SDL_CreateRenderer(window, "software") : NULL;
    if (!renderer) return fprintf(stderr, "%s\n", SDL_GetError()), 1;
    if (ask) {
        SDL_PropertiesID props = SDL_GetWindowProperties(window);
        Display *x = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, NULL);
        Atom full = XInternAtom(x, "_NET_WM_STATE_FULLSCREEN", False);
        XChangeProperty(x, SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0), XInternAtom(x, "_NET_WM_STATE", False),
                        XA_ATOM, 32, PropModeReplace, (unsigned char *)&full, 1);
        SDL_ShowWindow(window);
    }
    fprintf(log, "driver %s\n", SDL_GetCurrentVideoDriver());
    for (;;) {
        SDL_Event event;
        while (SDL_PollEvent(&event)) {
            if (event.type == SDL_EVENT_QUIT) return 0;
            if (event.type == SDL_EVENT_KEY_DOWN) fprintf(log, "key %s\n", SDL_GetKeyName(event.key.key));
        }
        fflush(log);
        SDL_SetRenderDrawColor(renderer, rgb >> 16, rgb >> 8, rgb, 255);
        SDL_RenderClear(renderer);
        SDL_RenderPresent(renderer);
        SDL_Delay(50);
    }
}
