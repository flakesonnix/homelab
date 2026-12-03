/* Persistent virtual pointer for the private Aqua test compositor, so GTK seat
 * grabs remain valid while the test moves between a dock group and its menu. */
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wayland-client.h>
#include "virtual-pointer.h"

static struct zwlr_virtual_pointer_manager_v1 *manager;

static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    if (!strcmp(interface, zwlr_virtual_pointer_manager_v1_interface.name))
        manager = wl_registry_bind(registry, name, &zwlr_virtual_pointer_manager_v1_interface, 1);
}

static void removed(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener registry_listener = { global, removed };

static uint32_t now(void) {
    struct timespec value;
    if (clock_gettime(CLOCK_MONOTONIC, &value)) exit(1);
    return (uint32_t)((uint64_t)value.tv_sec * 1000 + value.tv_nsec / 1000000);
}

int main(int argc, char **argv) {
    unsigned width, height;
    if (argc != 3 || sscanf(argv[1], "%u", &width) != 1 ||
        sscanf(argv[2], "%u", &height) != 1 || !width || !height) return 2;
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) return 1;
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    if (wl_display_roundtrip(display) < 0 || !manager) return 1;
    struct zwlr_virtual_pointer_v1 *pointer =
        zwlr_virtual_pointer_manager_v1_create_virtual_pointer(manager, NULL);
    if (wl_display_roundtrip(display) < 0) return 1;
    setvbuf(stdout, NULL, _IOLBF, 0);
    puts("ready");
    char *line = NULL;
    size_t size = 0;
    while (getline(&line, &size, stdin) >= 0) {
        line[strcspn(line, "\n")] = 0;
        unsigned x, y;
        if (sscanf(line, "move %u %u", &x, &y) == 2 && x < width && y < height) {
            zwlr_virtual_pointer_v1_motion_absolute(pointer, now(), x, y, width, height);
            zwlr_virtual_pointer_v1_frame(pointer);
        } else if (!strcmp(line, "click left") || !strcmp(line, "click right")) {
            uint32_t button = !strcmp(line, "click left") ? 0x110 : 0x111;
            zwlr_virtual_pointer_v1_button(pointer, now(), button, WL_POINTER_BUTTON_STATE_PRESSED);
            zwlr_virtual_pointer_v1_frame(pointer);
            if (wl_display_roundtrip(display) < 0) return 1;
            /* Let GTK handle the press and acquire its popup grab before the
             * release, as with a physical click rather than a zero-time tap. */
            struct timespec delay = { .tv_nsec = 60000000 };
            nanosleep(&delay, NULL);
            zwlr_virtual_pointer_v1_button(pointer, now(), button, WL_POINTER_BUTTON_STATE_RELEASED);
            zwlr_virtual_pointer_v1_frame(pointer);
        } else return 2;
        if (wl_display_roundtrip(display) < 0) return 1;
        puts("ok");
    }
    free(line);
    zwlr_virtual_pointer_v1_destroy(pointer);
    zwlr_virtual_pointer_manager_v1_destroy(manager);
    wl_registry_destroy(registry);
    wl_display_disconnect(display);
    return 0;
}
