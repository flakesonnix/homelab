/* App-aware operations using compositor-owned handles, never PIDs or shell text.
 * Close requests preserve clients' opportunity to prompt about unsaved work.
 */
#define _POSIX_C_SOURCE 200809L
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wayland-client.h>
#include "toplevel.h"

struct window {
    struct window *next;
    struct zwlr_foreign_toplevel_handle_v1 *handle;
    char *app_id, *title;
    bool active, minimized, maximized, fullscreen;
};

static struct window *windows, **tail = &windows;
static struct zwlr_foreign_toplevel_manager_v1 *manager;
static struct wl_seat *seat;

static void fail(const char *message) {
    fprintf(stderr, "aqua-windows: %s\n", message);
    exit(1);
}

static void replace(char **destination, const char *source) {
    char *value = strdup(source);
    if (!value) fail("out of memory");
    free(*destination);
    *destination = value;
}

static void title(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle, const char *value) {
    replace(&((struct window *)data)->title, value);
}

static void app_id(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle, const char *value) {
    replace(&((struct window *)data)->app_id, value);
}

static void output(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle, struct wl_output *value) {}
static void done(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle) {}
static void parent(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                   struct zwlr_foreign_toplevel_handle_v1 *value) {}

static void state(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle, struct wl_array *values) {
    struct window *window = data;
    window->active = window->minimized = window->maximized = window->fullscreen = false;
    uint32_t *value;
    wl_array_for_each(value, values) {
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_ACTIVATED) window->active = true;
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MINIMIZED) window->minimized = true;
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MAXIMIZED) window->maximized = true;
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_FULLSCREEN) window->fullscreen = true;
    }
}

static void closed(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle) {
    ((struct window *)data)->handle = NULL;
    zwlr_foreign_toplevel_handle_v1_destroy(handle);
}

static const struct zwlr_foreign_toplevel_handle_v1_listener window_listener = {
    .title = title, .app_id = app_id, .output_enter = output, .output_leave = output,
    .state = state, .done = done, .closed = closed, .parent = parent,
};

static void toplevel(void *data, struct zwlr_foreign_toplevel_manager_v1 *source,
                     struct zwlr_foreign_toplevel_handle_v1 *handle) {
    struct window *window = calloc(1, sizeof(*window));
    if (!window) fail("out of memory");
    window->handle = handle;
    *tail = window;
    tail = &window->next;
    zwlr_foreign_toplevel_handle_v1_add_listener(handle, &window_listener, window);
}

static void finished(void *data, struct zwlr_foreign_toplevel_manager_v1 *source) {}

static const struct zwlr_foreign_toplevel_manager_v1_listener manager_listener = {
    .toplevel = toplevel, .finished = finished,
};

static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    if (!manager && strcmp(interface, zwlr_foreign_toplevel_manager_v1_interface.name) == 0) {
        manager = wl_registry_bind(registry, name, &zwlr_foreign_toplevel_manager_v1_interface,
                                   version < 3 ? version : 3);
        zwlr_foreign_toplevel_manager_v1_add_listener(manager, &manager_listener, NULL);
    } else if (!seat && strcmp(interface, wl_seat_interface.name) == 0) {
        seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
    }
}

static void global_remove(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener registry_listener = { .global = global, .global_remove = global_remove };

static bool same_app(const struct window *a, const struct window *b) {
    /* An absent/empty app_id must never group unrelated clients together. */
    return a == b || (a->app_id && b->app_id && a->app_id[0] &&
                      strcmp(a->app_id, b->app_id) == 0);
}

static void json_string(const char *value) {
    putchar('"');
    for (const unsigned char *p = (const unsigned char *)(value ? value : ""); *p; ++p) {
        if (*p == '"' || *p == '\\') printf("\\%c", *p);
        else if (*p < 32) printf("\\u%04x", *p);
        else putchar(*p);
    }
    putchar('"');
}

static void list(void) {
    bool first = true;
    putchar('[');
    for (struct window *w = windows; w; w = w->next) {
        if (!w->handle) continue;
        if (!first) putchar(',');
        first = false;
        fputs("{\"app_id\":", stdout);
        json_string(w->app_id);
        fputs(",\"title\":", stdout);
        json_string(w->title);
        printf(",\"active\":%s,\"minimized\":%s,\"maximized\":%s,\"fullscreen\":%s}",
               w->active ? "true" : "false", w->minimized ? "true" : "false",
               w->maximized ? "true" : "false", w->fullscreen ? "true" : "false");
    }
    puts("]");
}

static void switch_app(struct window *focused, bool reverse) {
    size_t count = 0, current = 0;
    for (struct window *w = windows; w; w = w->next) if (w->handle) ++count;
    struct window **groups = calloc(count ? count : 1, sizeof(*groups));
    if (!groups) fail("out of memory");
    size_t length = 0;
    for (struct window *w = windows; w; w = w->next) {
        if (!w->handle) continue;
        size_t i;
        for (i = 0; i < length && !same_app(w, groups[i]); ++i) {}
        if (i == length) groups[length++] = w;
        if (focused && same_app(w, focused)) current = i;
    }
    if (length && seat) {
        size_t next = focused ? (current + (reverse ? length - 1 : 1)) % length : 0;
        for (struct window *w = windows; w; w = w->next) {
            if (w->handle && same_app(w, groups[next]))
                zwlr_foreign_toplevel_handle_v1_unset_minimized(w->handle);
        }
        zwlr_foreign_toplevel_handle_v1_activate(groups[next]->handle, seat);
    }
    free(groups);
}

int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "list") && strcmp(argv[1], "next-app") &&
        strcmp(argv[1], "previous-app") && strcmp(argv[1], "close-app") &&
        strcmp(argv[1], "hide-app") && strcmp(argv[1], "hide-others"))) {
        fputs("Usage: aqua-windows list|next-app|previous-app|close-app|hide-app|hide-others\n", stderr);
        return 2;
    }
    alarm(5);
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) fail("cannot connect to this Wayland session");
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    if (wl_display_roundtrip(display) < 0 || !manager) fail("foreign-toplevel management unavailable");
    /* Manager binding, handle creation and per-handle properties are separate
     * protocol exchanges. Collect the complete initial snapshot before acting. */
    if (wl_display_roundtrip(display) < 0 || wl_display_roundtrip(display) < 0)
        fail("cannot enumerate windows");
    struct window *focused = NULL;
    for (struct window *w = windows; w; w = w->next) if (w->handle && w->active) focused = w;
    if (!strcmp(argv[1], "list")) list();
    else if (!strcmp(argv[1], "next-app") || !strcmp(argv[1], "previous-app"))
        switch_app(focused, !strcmp(argv[1], "previous-app"));
    else if (focused) {
        for (struct window *w = windows; w; w = w->next) {
            if (!w->handle) continue;
            bool matching = same_app(w, focused);
            if (!strcmp(argv[1], "close-app") && matching)
                zwlr_foreign_toplevel_handle_v1_close(w->handle);
            else if ((!strcmp(argv[1], "hide-app") && matching) ||
                     (!strcmp(argv[1], "hide-others") && !matching))
                zwlr_foreign_toplevel_handle_v1_set_minimized(w->handle);
        }
    }
    int result = wl_display_roundtrip(display) < 0;
    wl_display_disconnect(display);
    while (windows) {
        struct window *next = windows->next;
        free(windows->app_id);
        free(windows->title);
        free(windows);
        windows = next;
    }
    return result;
}
