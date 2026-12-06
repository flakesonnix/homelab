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
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <xkbcommon/xkbcommon.h>
#include <xkbcommon/xkbcommon-keysyms.h>
#include <gtk/gtk.h>
#include <gdk/gdkwayland.h>
#include <gtk-layer-shell.h>
#include <gio/gdesktopappinfo.h>
#include <gio/gunixsocketaddress.h>
#include <json-glib/json-glib.h>
#include <systemd/sd-daemon.h>
#include <wayland-client.h>
#include "toplevel.h"

struct window {
    struct window *next;
    struct zwlr_foreign_toplevel_handle_v1 *handle;
    char *app_id, *title;
    bool active, minimized, maximized, fullscreen;
    bool hidden_by_aqua;
    uint64_t id, recency;
};

static struct window *windows, **tail = &windows;
static struct zwlr_foreign_toplevel_manager_v1 *manager;
static struct wl_seat *seat;
static struct wl_display *display;
static struct window *last_focused;
static uint64_t serial, clock_serial;
static bool daemon_mode, dock_mode, ui_open, ui_overview;
static GtkWidget *ui_window, *ui_cards, *ui_hint, *ui_scroll;
static struct window **ui_order;
static size_t ui_length, ui_selected;
static guint release_poll;
static guint ui_columns;
static struct wl_keyboard *ui_keyboard;
static struct xkb_context *key_context;
static struct xkb_keymap *key_map;
static struct xkb_state *key_state;
static GHashTable *cmd_keys;
static bool keyboard_entered;
static GList *desktop_apps;
static void ui_render(void);
static void ui_finish(bool activate);
static void dock_changed(void);
static void dock_invalidate(void);
static int dock_execute(const char *command, FILE *stream);

static gboolean prune_closed(gpointer data) {
    if (ui_open) return G_SOURCE_REMOVE;
    struct window **p = &windows;
    while (*p) {
        struct window *w = *p;
        if (!w->handle) {
            *p = w->next;
            free(w->app_id);
            free(w->title);
            free(w);
        } else p = &w->next;
    }
    tail = p;
    return G_SOURCE_REMOVE;
}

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
static void done(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle) {
    if (dock_mode) dock_changed();
}
static void parent(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                   struct zwlr_foreign_toplevel_handle_v1 *value) {}

static void state(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle, struct wl_array *values) {
    struct window *window = data;
    bool was_active = window->active;
    window->active = window->minimized = window->maximized = window->fullscreen = false;
    uint32_t *value;
    wl_array_for_each(value, values) {
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_ACTIVATED) window->active = true;
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MINIMIZED) window->minimized = true;
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MAXIMIZED) window->maximized = true;
        if (*value == ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_FULLSCREEN) window->fullscreen = true;
    }
    if (window->active && !was_active) {
        window->recency = ++clock_serial;
        last_focused = window;
    }
    if (!window->minimized) window->hidden_by_aqua = false;
}

static void closed(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle) {
    struct window *w = data;
    w->handle = NULL;
    if (last_focused == w) last_focused = NULL;
    zwlr_foreign_toplevel_handle_v1_destroy(handle);
    if (daemon_mode || dock_mode) {
        if (dock_mode) dock_changed();
        if (ui_open) ui_render();
        g_idle_add(prune_closed, NULL);
    }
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
    window->id = ++serial;
    *tail = window;
    tail = &window->next;
    zwlr_foreign_toplevel_handle_v1_add_listener(handle, &window_listener, window);
}

static void finished(void *data, struct zwlr_foreign_toplevel_manager_v1 *source) {}

static const struct zwlr_foreign_toplevel_manager_v1_listener manager_listener = {
    .toplevel = toplevel, .finished = finished,
};

/* This keyboard resource receives events only while our own layer surface has
 * focus. Track Cmd from enter's pressed-key array as well as modifiers: labwc's
 * virtual-keyboard focus-enter can report physical-group modifiers as zero. */
static bool is_cmd(uint32_t code) {
    if (!key_map || code > UINT32_MAX - 8) return false;
    const xkb_keysym_t *symbols;
    int count = xkb_keymap_key_get_syms_by_level(key_map, code + 8, 0, 0, &symbols);
    for (int i = 0; i < count; ++i)
        if (symbols[i] == XKB_KEY_Super_L || symbols[i] == XKB_KEY_Super_R) return true;
    return false;
}

static bool cmd_held(void) {
    return (cmd_keys && g_hash_table_size(cmd_keys)) ||
        (key_state && xkb_state_mod_name_is_active(key_state, XKB_MOD_NAME_LOGO, XKB_STATE_MODS_EFFECTIVE) > 0);
}

static void keyboard_map(void *data, struct wl_keyboard *keyboard, uint32_t format, int fd, uint32_t size) {
    if (format != WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 || !size) { close(fd); return; }
    char *source = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (source == MAP_FAILED) return;
    if (!key_context) key_context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    struct xkb_keymap *map = xkb_keymap_new_from_buffer(key_context, source, size - 1,
        XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS);
    munmap(source, size);
    if (!map) return;
    if (key_state) xkb_state_unref(key_state);
    if (key_map) xkb_keymap_unref(key_map);
    key_map = map;
    key_state = xkb_state_new(map);
}

static void keyboard_enter(void *data, struct wl_keyboard *keyboard, uint32_t sequence,
                           struct wl_surface *surface, struct wl_array *keys) {
    if (!cmd_keys) cmd_keys = g_hash_table_new(g_direct_hash, g_direct_equal);
    g_hash_table_remove_all(cmd_keys);
    uint32_t *code;
    wl_array_for_each(code, keys) if (is_cmd(*code)) g_hash_table_add(cmd_keys, GUINT_TO_POINTER(*code));
    keyboard_entered = true;
}

static void keyboard_leave(void *data, struct wl_keyboard *keyboard, uint32_t sequence, struct wl_surface *surface) {
    keyboard_entered = false;
    if (cmd_keys) g_hash_table_remove_all(cmd_keys);
    if (ui_open) ui_finish(false);
}

static void keyboard_key(void *data, struct wl_keyboard *keyboard, uint32_t sequence,
                         uint32_t time, uint32_t code, uint32_t state_value) {
    if (!is_cmd(code)) return;
    if (!cmd_keys) cmd_keys = g_hash_table_new(g_direct_hash, g_direct_equal);
    if (state_value == WL_KEYBOARD_KEY_STATE_PRESSED) g_hash_table_add(cmd_keys, GUINT_TO_POINTER(code));
    else g_hash_table_remove(cmd_keys, GUINT_TO_POINTER(code));
}

static void keyboard_modifiers(void *data, struct wl_keyboard *keyboard, uint32_t sequence,
                              uint32_t depressed, uint32_t latched, uint32_t locked, uint32_t group) {
    if (key_state) xkb_state_update_mask(key_state, depressed, latched, locked, 0, 0, group);
}

static const struct wl_keyboard_listener keyboard_listener = {
    .keymap = keyboard_map, .enter = keyboard_enter, .leave = keyboard_leave,
    .key = keyboard_key, .modifiers = keyboard_modifiers,
};

static void seat_capabilities(void *data, struct wl_seat *source, uint32_t capabilities) {
    if ((capabilities & WL_SEAT_CAPABILITY_KEYBOARD) && !ui_keyboard) {
        ui_keyboard = wl_seat_get_keyboard(source);
        wl_keyboard_add_listener(ui_keyboard, &keyboard_listener, NULL);
    } else if (!(capabilities & WL_SEAT_CAPABILITY_KEYBOARD) && ui_keyboard) {
        wl_keyboard_destroy(ui_keyboard);
        ui_keyboard = NULL;
        keyboard_entered = false;
        if (cmd_keys) g_hash_table_remove_all(cmd_keys);
        if (ui_open) ui_finish(false);
    }
}

static const struct wl_seat_listener seat_listener = { .capabilities = seat_capabilities };

static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    if (!manager && strcmp(interface, zwlr_foreign_toplevel_manager_v1_interface.name) == 0) {
        manager = wl_registry_bind(registry, name, &zwlr_foreign_toplevel_manager_v1_interface,
                                   version < 3 ? version : 3);
        zwlr_foreign_toplevel_manager_v1_add_listener(manager, &manager_listener, NULL);
    } else if (!seat && strcmp(interface, wl_seat_interface.name) == 0) {
        seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
        if (daemon_mode) wl_seat_add_listener(seat, &seat_listener, NULL);
    }
}

static void global_remove(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener registry_listener = { .global = global, .global_remove = global_remove };

static bool same_app(const struct window *a, const struct window *b) {
    /* An absent/empty app_id must never group unrelated clients together. */
    return a == b || (a->app_id && b->app_id && a->app_id[0] &&
                      strcmp(a->app_id, b->app_id) == 0);
}

static void json_string(FILE *stream, const char *value) {
    fputc('"', stream);
    for (const unsigned char *p = (const unsigned char *)(value ? value : ""); *p; ++p) {
        if (*p == '"' || *p == '\\') fprintf(stream, "\\%c", *p);
        else if (*p < 32) fprintf(stream, "\\u%04x", *p);
        else fputc(*p, stream);
    }
    fputc('"', stream);
}

static void list(FILE *stream) {
    bool first = true;
    fputc('[', stream);
    for (struct window *w = windows; w; w = w->next) {
        if (!w->handle) continue;
        if (!first) fputc(',', stream);
        first = false;
        fputs("{\"app_id\":", stream);
        json_string(stream, w->app_id);
        fputs(",\"title\":", stream);
        json_string(stream, w->title);
        fprintf(stream, ",\"id\":%" PRIu64 ",\"recency\":%" PRIu64 ",\"active\":%s,\"minimized\":%s,\"maximized\":%s,\"fullscreen\":%s}",
               w->id, w->recency,
               w->active ? "true" : "false", w->minimized ? "true" : "false",
               w->maximized ? "true" : "false", w->fullscreen ? "true" : "false");
    }
    fputs("]\n", stream);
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

static int recent_first(const void *a, const void *b) {
    const struct window *left = *(struct window *const *)a, *right = *(struct window *const *)b;
    if (left->recency != right->recency) return left->recency > right->recency ? -1 : 1;
    return left->id < right->id ? -1 : left->id != right->id;
}

static struct window *focused_window(void) {
    if (ui_open && ui_selected < ui_length) return ui_order[ui_selected];
    for (struct window *w = windows; w; w = w->next) if (w->handle && w->active) return w;
    return daemon_mode && last_focused && last_focused->handle ? last_focused : NULL;
}

static bool preferred_window(const struct window *candidate, const struct window *current) {
    if (!current) return true;
    bool available = !candidate->minimized || candidate->hidden_by_aqua;
    bool current_available = !current->minimized || current->hidden_by_aqua;
    return available != current_available ? available : candidate->recency > current->recency;
}

static void activate_window(struct window *target, bool whole_app) {
    if (!target || !target->handle || !seat) return;
    for (struct window *w = windows; w; w = w->next) {
        if (w->handle && (w == target || (whole_app && same_app(w, target) && w->hidden_by_aqua))) {
            zwlr_foreign_toplevel_handle_v1_unset_minimized(w->handle);
            w->hidden_by_aqua = false;
        }
    }
    zwlr_foreign_toplevel_handle_v1_activate(target->handle, seat);
    wl_display_flush(display);
}

static void ui_finish(bool activate) {
    if (!ui_open) return;
    struct window *target = ui_selected < ui_length ? ui_order[ui_selected] : NULL;
    bool whole_app = !ui_overview;
    ui_open = false;
    if (release_poll) { g_source_remove(release_poll); release_poll = 0; }
    gtk_widget_hide(ui_window);
    if (activate) activate_window(target, whole_app);
    g_clear_pointer(&ui_order, g_free);
    ui_length = ui_selected = 0;
    g_idle_add(prune_closed, NULL);
}

static void card_clicked(GtkButton *button, gpointer data) {
    ui_selected = GPOINTER_TO_UINT(data);
    ui_finish(true);
}

static void refresh_desktop_apps(GAppInfoMonitor *monitor, gpointer data) {
    g_list_free_full(desktop_apps, g_object_unref);
    desktop_apps = g_app_info_get_all();
    if (dock_mode) dock_invalidate();
}

static GDesktopAppInfo *desktop_info(const char *app) {
    if (!app || !*app || strchr(app, '/')) return NULL;
    char *id = g_str_has_suffix(app, ".desktop") ? g_strdup(app) : g_strconcat(app, ".desktop", NULL);
    GDesktopAppInfo *info = g_desktop_app_info_new(id);
    /* Wayland app_id, desktop filename and X11 StartupWMClass often differ.
     * Match identifiers, never window titles or arbitrary fuzzy search results. */
    for (GList *p = desktop_apps; !info && p; p = p->next) {
        if (!G_IS_DESKTOP_APP_INFO(p->data)) continue;
        GDesktopAppInfo *candidate = p->data;
        const char *candidate_id = g_app_info_get_id(G_APP_INFO(candidate));
        const char *wm_class = g_desktop_app_info_get_startup_wm_class(candidate);
        if ((candidate_id && !g_ascii_strcasecmp(candidate_id, id)) ||
            (wm_class && !g_ascii_strcasecmp(wm_class, app))) info = g_object_ref(candidate);
    }
    g_free(id);
    return info;
}

static GtkWidget *app_icon(GIcon *icon, const char *app, int size, GtkWidget *widget) {
    GtkIconTheme *theme = gtk_icon_theme_get_default();
    int scale = gtk_widget_get_scale_factor(widget);
    GtkIconInfo *lookup = icon ? gtk_icon_theme_lookup_by_gicon_for_scale(theme, icon,
        size, scale, GTK_ICON_LOOKUP_FORCE_SIZE) : NULL;
    GdkPixbuf *pixels = lookup ? gtk_icon_info_load_icon(lookup, NULL) : NULL;
    if (lookup) g_object_unref(lookup);
    const char *fallbacks[] = { app && *app ? app : "application-x-executable",
        "application-x-executable", "image-missing", NULL };
    for (size_t i = 0; !pixels && fallbacks[i]; ++i)
        pixels = gtk_icon_theme_load_icon_for_scale(theme, fallbacks[i], size, scale,
            GTK_ICON_LOOKUP_FORCE_SIZE, NULL);
    if (!pixels) return gtk_image_new_from_icon_name("image-missing", GTK_ICON_SIZE_DIALOG);
    cairo_surface_t *surface = gdk_cairo_surface_create_from_pixbuf(pixels, scale, NULL);
    GtkWidget *image = gtk_image_new_from_surface(surface);
    cairo_surface_destroy(surface);
    g_object_unref(pixels);
    return image;
}

static void scroll_selection(GtkWidget *widget, GtkAllocation *allocation, gpointer data) {
    if (!ui_open) return;
    GtkFlowBoxChild *child = gtk_flow_box_get_child_at_index(GTK_FLOW_BOX(ui_cards), (gint)ui_selected);
    if (!child) return;
    GtkAllocation card;
    gtk_widget_get_allocation(GTK_WIDGET(child), &card);
    gtk_adjustment_clamp_page(gtk_scrolled_window_get_hadjustment(GTK_SCROLLED_WINDOW(ui_scroll)),
                             card.x, card.x + card.width);
    gtk_adjustment_clamp_page(gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(ui_scroll)),
                             card.y, card.y + card.height);
}

static void ui_render(void) {
    if (!ui_open) return;
    /* Freeze ordering while Cmd is held. Only replace/remove closed handles. */
    size_t length = 0, selected = 0;
    for (size_t i = 0; i < ui_length; ++i) {
        struct window *w = ui_order[i];
        if (!w->handle && !ui_overview) {
            for (struct window *candidate = windows; candidate; candidate = candidate->next) {
                if (candidate->handle && same_app(candidate, w)) { w = candidate; break; }
            }
        }
        if (!w->handle) continue;
        if (i <= ui_selected) selected = length;
        ui_order[length++] = w;
    }
    ui_length = length;
    if (!length) { ui_finish(false); return; }
    ui_selected = selected;
    GList *children = gtk_container_get_children(GTK_CONTAINER(ui_cards));
    for (GList *p = children; p; p = p->next) gtk_widget_destroy(p->data);
    g_list_free(children);
    for (size_t i = 0; i < ui_length; ++i) {
        struct window *w = ui_order[i];
        GDesktopAppInfo *info = desktop_info(w->app_id);
        const char *name = info ? g_app_info_get_display_name(G_APP_INFO(info))
            : w->app_id && *w->app_id ? w->app_id : "Application";
        GtkWidget *button = gtk_button_new();
        GtkStyleContext *style = gtk_widget_get_style_context(button);
        gtk_style_context_add_class(style, "aqua-card");
        if (i == ui_selected) gtk_style_context_add_class(style, "selected");
        GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
        GtkWidget *image = app_icon(info ? g_app_info_get_icon(G_APP_INFO(info)) : NULL,
                                   w->app_id, ui_overview ? 40 : 64, ui_window);
        gtk_box_pack_start(GTK_BOX(box), image, FALSE, FALSE, 0);
        GtkWidget *label = gtk_label_new(ui_overview ? w->title : name);
        gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
        gtk_label_set_max_width_chars(GTK_LABEL(label), ui_overview ? 20 : 12);
        gtk_box_pack_start(GTK_BOX(box), label, FALSE, FALSE, 0);
        gtk_widget_set_tooltip_text(button, w->title);
        gtk_container_add(GTK_CONTAINER(button), box);
        g_signal_connect(button, "clicked", G_CALLBACK(card_clicked), GUINT_TO_POINTER((guint)i));
        gtk_container_add(GTK_CONTAINER(ui_cards), button);
        if (info) g_object_unref(info);
    }
    gtk_label_set_text(GTK_LABEL(ui_hint), ui_overview
        ? "Choose a window · Enter to focus · Esc to cancel"
        : "Release Cmd to switch · Tab / Shift+Tab · Esc to cancel");
    gtk_widget_show_all(ui_cards);
}

static gboolean check_cmd_release(gpointer data) {
    if (!ui_open || ui_overview) return G_SOURCE_REMOVE;
    if (!gtk_widget_get_mapped(ui_window)) return G_SOURCE_CONTINUE;
    if (!keyboard_entered) return G_SOURCE_CONTINUE;
    if (!cmd_held()) {
        ui_finish(true);
        return G_SOURCE_REMOVE;
    }
    return G_SOURCE_CONTINUE;
}

static void ui_show(bool overview, bool reverse) {
    if (!ui_open || ui_overview != overview) {
        if (ui_open) ui_finish(false);
        size_t count = 0;
        for (struct window *w = windows; w; w = w->next) if (w->handle) ++count;
        struct window **ordered = g_new0(struct window *, count ? count : 1);
        size_t length = 0;
        for (struct window *w = windows; w; w = w->next) if (w->handle) ordered[length++] = w;
        qsort(ordered, length, sizeof(*ordered), recent_first);
        ui_order = g_new0(struct window *, length ? length : 1);
        ui_length = 0;
        for (size_t i = 0; i < length; ++i) {
            bool duplicate = false;
            if (!overview) for (size_t j = 0; j < ui_length; ++j) {
                if (!same_app(ordered[i], ui_order[j])) continue;
                duplicate = true;
                if (preferred_window(ordered[i], ui_order[j])) ui_order[j] = ordered[i];
            }
            if (!duplicate) ui_order[ui_length++] = ordered[i];
        }
        g_free(ordered);
        if (!ui_length) { g_clear_pointer(&ui_order, g_free); return; }
        ui_overview = overview;
        ui_selected = 0;
        if (!overview && last_focused) ui_selected = reverse ? ui_length - 1 : 1 % ui_length;
        ui_open = true;
        GdkDisplay *gdk = gdk_display_get_default();
        GdkMonitor *monitor = gdk_display_get_primary_monitor(gdk);
        if (!monitor) monitor = gdk_display_get_monitor(gdk, 0);
        GdkRectangle geometry = { 0, 0, 1280, 720 };
        if (monitor) {
            gdk_monitor_get_geometry(monitor, &geometry);
            gtk_layer_set_monitor(GTK_WINDOW(ui_window), monitor);
        }
        ui_columns = overview ? (guint)MAX(1, MIN(4, (geometry.width - 80) / 164)) : (guint)ui_length;
        gtk_flow_box_set_min_children_per_line(GTK_FLOW_BOX(ui_cards), 1);
        gtk_flow_box_set_max_children_per_line(GTK_FLOW_BOX(ui_cards), ui_columns);
        gtk_flow_box_set_min_children_per_line(GTK_FLOW_BOX(ui_cards), ui_columns);
        int width = overview ? MIN(680, geometry.width - 80) : MIN((int)ui_length * 132, MIN(880, geometry.width - 80));
        int rows = (int)((ui_length + ui_columns - 1) / ui_columns);
        int height = overview ? MIN(rows * 124, MIN(360, geometry.height - 140)) : 160;
        gtk_widget_set_size_request(ui_scroll, MAX(180, width), MAX(110, height));
        ui_render();
        if (!ui_open) return;
        gtk_widget_show_all(ui_window);
        if (!overview) release_poll = g_timeout_add(80, check_cmd_release, NULL);
    } else {
        ui_selected = (ui_selected + (reverse ? ui_length - 1 : 1)) % ui_length;
        ui_render();
    }
}

static gboolean ui_key(GtkWidget *widget, GdkEventKey *event, gpointer data) {
    if (event->keyval == GDK_KEY_Escape) ui_finish(false);
    else if (event->keyval == GDK_KEY_Return || event->keyval == GDK_KEY_KP_Enter) ui_finish(true);
    else if (ui_length && (event->keyval == GDK_KEY_Tab || event->keyval == GDK_KEY_ISO_Left_Tab ||
             event->keyval == GDK_KEY_Left || event->keyval == GDK_KEY_Right ||
             event->keyval == GDK_KEY_Up || event->keyval == GDK_KEY_Down)) {
        bool reverse = event->keyval == GDK_KEY_Left || event->keyval == GDK_KEY_Up ||
            event->keyval == GDK_KEY_ISO_Left_Tab || (event->state & GDK_SHIFT_MASK);
        size_t amount = ui_overview && (event->keyval == GDK_KEY_Up || event->keyval == GDK_KEY_Down) ? ui_columns : 1;
        ui_selected = (ui_selected + (reverse ? ui_length - amount % ui_length : amount)) % ui_length;
        ui_render();
    } else return FALSE;
    return TRUE;
}

static void active_app(FILE *stream) {
    /* Overlay selection is not focus: do not publish an app before Cmd is
     * released. The topbar has one real label, not invisible task buttons. */
    struct window *active = NULL;
    for (struct window *w = windows; w; w = w->next)
        if (w->handle && w->active) active = w;
    if (!active && last_focused && last_focused->handle) active = last_focused;
    GDesktopAppInfo *info = active ? desktop_info(active->app_id) : NULL;
    const char *name = info ? g_app_info_get_display_name(G_APP_INFO(info))
        : active && active->app_id && *active->app_id ? active->app_id : "Aqua";
    fputs("{\"text\":", stream);
    json_string(stream, name);
    fputs(",\"tooltip\":", stream);
    json_string(stream, active ? active->title : "Aqua desktop");
    fputs("}\n", stream);
    if (info) g_object_unref(info);
}

static int execute(int argc, char **argv, FILE *stream) {
    if (dock_mode) return dock_execute(argv[1], stream);
    if (daemon_mode && wl_display_roundtrip(display) < 0) return 1;
    const char *command = argv[1];
    struct window *focused = focused_window();
    /* Explicit selectors never fall back to the background focus. App IDs are
     * exact here; focus-app separately accepts known launcher aliases. */
    if (argc > 2 && strcmp(command, "focus-app")) {
        focused = NULL;
        for (struct window *w = windows; w; w = w->next)
            for (int i = 2; w->handle && w->app_id && i < argc; ++i)
                if (!strcmp(w->app_id, argv[i]) && preferred_window(w, focused)) focused = w;
        if (!focused) return 5;
    }
    if (!strcmp(command, "list")) list(stream);
    else if (!strcmp(command, "active-app")) active_app(stream);
    else if (!strcmp(command, "close-window")) {
        if (focused && focused->handle) zwlr_foreign_toplevel_handle_v1_close(focused->handle);
    } else if (!strcmp(command, "minimize-window")) {
        if (focused && focused->handle) {
            if (ui_open) ui_finish(false);
            focused->hidden_by_aqua = false;
            zwlr_foreign_toplevel_handle_v1_set_minimized(focused->handle);
        }
    } else if (!strcmp(command, "toggle-fullscreen")) {
        if (focused && focused->handle) {
            if (focused->fullscreen) zwlr_foreign_toplevel_handle_v1_unset_fullscreen(focused->handle);
            else zwlr_foreign_toplevel_handle_v1_set_fullscreen(focused->handle, NULL);
            if (ui_open) ui_finish(true);
        }
    } else if (!strcmp(command, "ui-state")) {
        fprintf(stream, "{\"visible\":%s,\"overview\":%s,\"selected\":%" PRIu64 ",\"order\":[",
                ui_open ? "true" : "false", ui_overview ? "true" : "false",
                ui_open && ui_selected < ui_length ? ui_order[ui_selected]->id : 0);
        for (size_t i = 0; i < ui_length; ++i) fprintf(stream, "%s%" PRIu64, i ? "," : "", ui_order[i]->id);
        fputs("]}\n", stream);
    } else if (!strcmp(command, "overview")) {
        if (!daemon_mode) {
            fputs("aqua-windows: overview requires aqua-windows.service\n", stderr);
            return 3;
        }
        ui_show(true, false);
    } else if (!strcmp(command, "next-app") || !strcmp(command, "previous-app")) {
        if (daemon_mode) ui_show(false, !strcmp(command, "previous-app"));
        else switch_app(focused, !strcmp(command, "previous-app"));
    } else if (!strcmp(command, "focus-app")) {
        struct window *target = NULL;
        for (struct window *w = windows; w; w = w->next) if (w->handle && w->app_id)
            for (int i = 2; i < argc; ++i) if (!g_ascii_strcasecmp(w->app_id, argv[i]))
                if (preferred_window(w, target)) target = w;
        if (!target) return 5;
        if (ui_open) ui_finish(false);
        activate_window(target, true);
    } else if (focused) {
        if (ui_open && (!strcmp(command, "hide-app") || !strcmp(command, "hide-others")))
            ui_finish(false);
        for (struct window *w = windows; w; w = w->next) {
            if (!w->handle) continue;
            bool matching = same_app(w, focused);
            if (argc > 2) {
                matching = false;
                for (int i = 2; w->app_id && i < argc; ++i)
                    if (!strcmp(w->app_id, argv[i])) matching = true;
            }
            if (!strcmp(command, "close-app") && matching)
                zwlr_foreign_toplevel_handle_v1_close(w->handle);
            else if ((!strcmp(command, "hide-app") && matching) ||
                     (!strcmp(command, "hide-others") && !matching)) {
                if (!w->minimized) w->hidden_by_aqua = true;
                zwlr_foreign_toplevel_handle_v1_set_minimized(w->handle);
            }
        }
    }
    return wl_display_roundtrip(display) < 0;
}

static char *control_path(void) {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    return runtime && *runtime ? g_build_filename(runtime, dock_mode ? "aqua-dock" : "aqua-windows", "control.sock", NULL) : NULL;
}

static bool valid_command(int argc, char **argv) {
    if (argc >= 3 && (!strcmp(argv[1], "focus-app") || !strcmp(argv[1], "close-app") ||
                     !strcmp(argv[1], "hide-app") || !strcmp(argv[1], "hide-others"))) return true;
    if (argc != 2) return false;
    const char *commands[] = { "list", "active-app", "watch-active-app", "ui-state", "next-app", "previous-app", "close-app", "close-window",
        "minimize-window", "toggle-fullscreen",
        "hide-app", "hide-others", "overview", "daemon", "dock", "dock-focus", "dock-state", NULL };
    for (size_t i = 0; commands[i]; ++i) if (!strcmp(argv[1], commands[i])) return true;
    return false;
}

/* Private, bounded GVariant messages: app IDs are data, never shell commands or
 * newline-delimited selectors. No focus history is written to persistent disk. */
static gboolean incoming(GSocketService *service, GSocketConnection *connection,
                         GObject *source, gpointer data) {
    GSocket *socket = g_socket_connection_get_socket(connection);
    g_socket_set_timeout(socket, 1);
    GInputStream *input = g_io_stream_get_input_stream(G_IO_STREAM(connection));
    GOutputStream *output = g_io_stream_get_output_stream(G_IO_STREAM(connection));
    uint32_t size;
    gsize received;
    if (!g_input_stream_read_all(input, &size, sizeof(size), &received, NULL, NULL) || received != sizeof(size)) goto out;
    size = GUINT32_FROM_BE(size);
    if (!size || size > 65536) goto out;
    char *payload = g_malloc(size);
    if (!g_input_stream_read_all(input, payload, size, &received, NULL, NULL) || received != size) { g_free(payload); goto out; }
    GBytes *bytes = g_bytes_new_take(payload, size);
    GVariant *request = g_variant_ref_sink(g_variant_new_from_bytes(G_VARIANT_TYPE("as"), bytes, FALSE));
    g_bytes_unref(bytes);
    if (!g_variant_is_normal_form(request)) { g_variant_unref(request); goto out; }
    gsize count;
    char **arguments = g_variant_dup_strv(request, &count);
    g_variant_unref(request);
    if (!count || count > 64 || !valid_command((int)count, arguments) ||
        !strcmp(arguments[1], "daemon") || !strcmp(arguments[1], "dock") ||
        !strcmp(arguments[1], "watch-active-app") ||
        (dock_mode != g_str_has_prefix(arguments[1], "dock-"))) { g_strfreev(arguments); goto out; }
    char *result = NULL;
    size_t length = 0;
    FILE *stream = open_memstream(&result, &length);
    if (!stream) { g_strfreev(arguments); goto out; }
    int status = execute((int)count, arguments, stream);
    fclose(stream);
    g_strfreev(arguments);
    if (length > 1048576) { free(result); goto out; }
    uint32_t response[] = { GUINT32_TO_BE((uint32_t)status), GUINT32_TO_BE((uint32_t)length) };
    g_output_stream_write_all(output, response, sizeof(response), NULL, NULL, NULL);
    if (length) g_output_stream_write_all(output, result, length, NULL, NULL, NULL);
    free(result);
out:
    g_io_stream_close(G_IO_STREAM(connection), NULL, NULL);
    return TRUE;
}

static int remote_command(int argc, char **argv) {
    char *path = control_path();
    if (!path) return -1;
    GSocketClient *client = g_socket_client_new();
    g_socket_client_set_timeout(client, 3);
    GSocketAddress *address = g_unix_socket_address_new(path);
    g_free(path);
    GError *error = NULL;
    GSocketConnection *connection = g_socket_client_connect(client, G_SOCKET_CONNECTABLE(address), NULL, &error);
    g_object_unref(address);
    g_object_unref(client);
    if (!connection) {
        bool absent = g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NOT_FOUND) ||
            g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CONNECTION_REFUSED);
        g_clear_error(&error);
        return absent ? -1 : 1;
    }
    GVariant *request = g_variant_ref_sink(g_variant_new_strv((const char *const *)argv, argc));
    GBytes *bytes = g_variant_get_data_as_bytes(request);
    gsize length;
    const void *payload = g_bytes_get_data(bytes, &length);
    uint32_t size = GUINT32_TO_BE((uint32_t)length), response[2];
    GOutputStream *output = g_io_stream_get_output_stream(G_IO_STREAM(connection));
    GInputStream *input = g_io_stream_get_input_stream(G_IO_STREAM(connection));
    gsize received;
    int status = 1;
    if (length <= 65536 && g_output_stream_write_all(output, &size, sizeof(size), NULL, NULL, NULL) &&
        g_output_stream_write_all(output, payload, length, NULL, NULL, NULL) &&
        g_input_stream_read_all(input, response, sizeof(response), &received, NULL, NULL) && received == sizeof(response)) {
        size = GUINT32_FROM_BE(response[1]);
        if (size <= 1048576) {
            char *result = g_malloc(size ? size : 1);
            if (g_input_stream_read_all(input, result, size, &received, NULL, NULL) && received == size) {
                fwrite(result, 1, size, stdout);
                status = (int)GUINT32_FROM_BE(response[0]);
            }
            g_free(result);
        }
    }
    g_bytes_unref(bytes);
    g_variant_unref(request);
    g_io_stream_close(G_IO_STREAM(connection), NULL, NULL);
    g_object_unref(connection);
    return status;
}

static void backend_init(void) {
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    if (wl_display_roundtrip(display) < 0 || !manager) fail("foreign-toplevel management unavailable");
    /* Manager binding, handle creation and per-handle properties are separate
     * protocol exchanges. Collect the complete initial snapshot before acting. */
    if (wl_display_roundtrip(display) < 0 || wl_display_roundtrip(display) < 0)
        fail("cannot enumerate windows");
}

static GSocketService *start_control(char **socket_path, int *lock_fd) {
    char *path = control_path();
    if (!path) fail("XDG_RUNTIME_DIR is required");
    char *directory = g_path_get_dirname(path);
    struct stat st;
    if (g_mkdir_with_parents(directory, 0700) || lstat(directory, &st) ||
        !S_ISDIR(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & 077)) fail("unsafe runtime directory");
    char *lockpath = g_build_filename(directory, "lock", NULL);
    int lock = open(lockpath, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    g_free(lockpath);
    g_free(directory);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB)) fail("another Aqua service is running");
    if (!lstat(path, &st)) {
        if (!S_ISSOCK(st.st_mode) || st.st_uid != geteuid()) fail("unsafe control socket");
        if (unlink(path)) fail("cannot remove stale socket");
    } else if (errno != ENOENT) fail("cannot inspect control socket");
    GSocketService *service = g_socket_service_new();
    GSocketAddress *address = g_unix_socket_address_new(path);
    if (!g_socket_listener_add_address(G_SOCKET_LISTENER(service), address, G_SOCKET_TYPE_STREAM,
                                       G_SOCKET_PROTOCOL_DEFAULT, NULL, NULL, NULL)) fail("cannot bind control socket");
    g_object_unref(address);
    if (chmod(path, 0600)) fail("cannot protect control socket");
    g_signal_connect(service, "incoming", G_CALLBACK(incoming), NULL);
    g_socket_service_start(service);
    *socket_path = path;
    *lock_fd = lock;
    return service;
}

#include "dock.c"

static int run_daemon(int argc, char **argv) {
    if (g_strcmp0(getenv("XDG_CURRENT_DESKTOP"), "aqua")) fail("daemon is restricted to Aqua sessions");
    char *path;
    int lock;
    GSocketService *service = start_control(&path, &lock);
    gtk_init(&argc, &argv);
    GdkDisplay *gdk = gdk_display_get_default();
    if (!GDK_IS_WAYLAND_DISPLAY(gdk)) fail("Wayland is required");
    /* Do not depend on the host's gtk-3.0/settings.ini or desktop schema setup. */
    g_object_set(gtk_settings_get_default(), "gtk-icon-theme-name", "Aqua", NULL);
    refresh_desktop_apps(NULL, NULL);
    GAppInfoMonitor *app_monitor = g_app_info_monitor_get();
    g_signal_connect(app_monitor, "changed", G_CALLBACK(refresh_desktop_apps), NULL);
    daemon_mode = true;
    display = gdk_wayland_display_get_wl_display(gdk);
    backend_init();
    ui_window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_widget_set_name(ui_window, "aqua-switcher");
    gtk_window_set_decorated(GTK_WINDOW(ui_window), FALSE);
    gtk_layer_init_for_window(GTK_WINDOW(ui_window));
    gtk_layer_set_namespace(GTK_WINDOW(ui_window), "aqua-switcher");
    gtk_layer_set_layer(GTK_WINDOW(ui_window), GTK_LAYER_SHELL_LAYER_OVERLAY);
    gtk_layer_set_keyboard_mode(GTK_WINDOW(ui_window), GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE);
    GdkVisual *visual = gdk_screen_get_rgba_visual(gtk_widget_get_screen(ui_window));
    if (visual) gtk_widget_set_visual(ui_window, visual);
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12);
    gtk_style_context_add_class(gtk_widget_get_style_context(box), "aqua-switcher-body");
    ui_scroll = gtk_scrolled_window_new(NULL, NULL);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(ui_scroll), GTK_POLICY_AUTOMATIC, GTK_POLICY_AUTOMATIC);
    ui_cards = gtk_flow_box_new();
    gtk_flow_box_set_selection_mode(GTK_FLOW_BOX(ui_cards), GTK_SELECTION_NONE);
    gtk_flow_box_set_homogeneous(GTK_FLOW_BOX(ui_cards), TRUE);
    gtk_widget_set_valign(ui_cards, GTK_ALIGN_START);
    g_signal_connect(ui_cards, "size-allocate", G_CALLBACK(scroll_selection), NULL);
    gtk_container_add(GTK_CONTAINER(ui_scroll), ui_cards);
    gtk_box_pack_start(GTK_BOX(box), ui_scroll, TRUE, TRUE, 0);
    ui_hint = gtk_label_new(NULL);
    gtk_style_context_add_class(gtk_widget_get_style_context(ui_hint), "aqua-switcher-hint");
    gtk_box_pack_start(GTK_BOX(box), ui_hint, FALSE, FALSE, 0);
    gtk_container_add(GTK_CONTAINER(ui_window), box);
    g_signal_connect(ui_window, "key-press-event", G_CALLBACK(ui_key), NULL);
    const char *config = getenv("AQUA_CONFIG_DIR");
    if (!config) fail("AQUA_CONFIG_DIR is required");
    char *css_path = g_build_filename(config, "switcher.css", NULL);
    GtkCssProvider *css = gtk_css_provider_new();
    if (!gtk_css_provider_load_from_path(css, css_path, NULL)) fail("cannot load switcher style");
    gtk_style_context_add_provider_for_screen(gdk_display_get_default_screen(gdk), GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    g_free(css_path);
    sd_notify(0, "READY=1");
    gtk_main();
    g_object_unref(service);
    unlink(path);
    g_free(path);
    close(lock);
    return 0;
}

static int watch_active_app(void) {
    /* Read-only native event stream: no periodic process spawning, keyboard
     * access, GUI surface, private IPC subscription or persisted focus log. */
    alarm(0);
    refresh_desktop_apps(NULL, NULL);
    g_signal_connect(g_app_info_monitor_get(), "changed", G_CALLBACK(refresh_desktop_apps), NULL);
    char *previous = NULL;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        char *result = NULL;
        size_t length = 0;
        FILE *stream = open_memstream(&result, &length);
        if (!stream) fail("cannot format active app");
        active_app(stream);
        fclose(stream);
        if (g_strcmp0(previous, result)) {
            fwrite(result, 1, length, stdout);
            fflush(stdout);
            free(previous);
            previous = result;
        } else free(result);
        prune_closed(NULL);
    } while (wl_display_dispatch(display) >= 0);
    free(previous);
    return 1;
}

int main(int argc, char **argv) {
    if (!valid_command(argc, argv)) {
        fputs("Usage: aqua-windows daemon|dock|dock-focus|dock-state|list|active-app|watch-active-app|ui-state|next-app|previous-app|overview|close-window|minimize-window|toggle-fullscreen|close-app [ID...]|hide-app [ID...]|hide-others [ID...]|focus-app ID...\n", stderr);
        return 2;
    }
    if (!strcmp(argv[1], "daemon")) return run_daemon(argc, argv);
    if (!strcmp(argv[1], "dock")) return run_dock(argc, argv);
    if (g_str_has_prefix(argv[1], "dock-")) {
        dock_mode = true;
        int result = remote_command(argc, argv);
        return result < 0 ? 3 : result;
    }
    bool watch = !strcmp(argv[1], "watch-active-app");
    if (!watch) {
        int remote = remote_command(argc, argv);
        if (remote >= 0) return remote;
    }
    alarm(5);
    display = wl_display_connect(NULL);
    if (!display) fail("cannot connect to this Wayland session");
    backend_init();
    if (watch) return watch_active_app();
    int result = execute(argc, argv, stdout);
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
