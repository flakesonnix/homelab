/* Native dock frontend, compiled with windows.c to share the protocol backend,
 * desktop lookup, icons and private IPC. No second window-identity scheme. */
struct dock_pin {
    char *name, *icon, *executable;
    char **command, **aliases;
    GDesktopAppInfo *info;
};

struct dock_item {
    char *key, *name;
    struct dock_pin *pin;
    GDesktopAppInfo *info;
    GArray *ids;
    GtkWidget *button, *dot;
    bool active;
};

static GtkWidget *dock_window, *dock_box, *dock_scroll, *dock_sensor, *dock_menu;
static GPtrArray *dock_pins, *dock_items;
static guint dock_idle, dock_hide_timer, dock_delay, dock_selected;
static int dock_icon_size;
static bool dock_keyboard, dock_hover, dock_pressed, dock_rebuild;
static char *dock_pending_menu;
static GdkEvent *dock_pending_event;

static struct window *dock_find_window(uint64_t id) {
    for (struct window *w = windows; w; w = w->next)
        if (w->handle && w->id == id) return w;
    return NULL;
}

static struct dock_item *dock_find_item(const char *key) {
    for (guint i = 0; dock_items && i < dock_items->len; ++i) {
        struct dock_item *item = g_ptr_array_index(dock_items, i);
        if (!strcmp(item->key, key)) return item;
    }
    return NULL;
}

static struct window *dock_representative(struct dock_item *item) {
    struct window *target = NULL;
    for (guint i = 0; i < item->ids->len; ++i) {
        struct window *w = dock_find_window(g_array_index(item->ids, uint64_t, i));
        if (w && preferred_window(w, target)) target = w;
    }
    return target;
}

static void dock_free_item(gpointer data) {
    struct dock_item *item = data;
    g_free(item->key);
    g_free(item->name);
    g_clear_object(&item->info);
    g_array_unref(item->ids);
    g_free(item);
}

static struct dock_item *dock_new_item(const char *key, struct dock_pin *pin, struct window *w) {
    struct dock_item *item = g_new0(struct dock_item, 1);
    item->key = g_strdup(key);
    item->pin = pin;
    item->ids = g_array_new(FALSE, FALSE, sizeof(uint64_t));
    item->info = w ? desktop_info(w->app_id) : NULL;
    item->name = g_strdup(pin ? pin->name : item->info ? g_app_info_get_display_name(G_APP_INFO(item->info))
                          : w && w->app_id && *w->app_id ? w->app_id : "Application");
    return item;
}

static bool dock_pin_matches(struct dock_pin *pin, struct window *w, GDesktopAppInfo *info) {
    if (!w->app_id || !*w->app_id) return false;
    for (guint i = 0; pin->aliases[i]; ++i)
        if (!g_ascii_strcasecmp(pin->aliases[i], w->app_id)) return true;
    /* Extra pins keep their argv intact. Infer identity only from the executable
     * and exact desktop/StartupWMClass metadata, never titles or fuzzy matches. */
    if (pin->aliases[0]) return false;
    bool match = !g_ascii_strcasecmp(pin->executable, w->app_id);
    if (pin->info && info)
        match |= !g_strcmp0(g_app_info_get_id(G_APP_INFO(pin->info)), g_app_info_get_id(G_APP_INFO(info)));
    return match;
}

static void dock_stop_hide_timer(void) {
    if (dock_hide_timer) { g_source_remove(dock_hide_timer); dock_hide_timer = 0; }
}

static gboolean dock_hide(gpointer data) {
    dock_hide_timer = 0;
    if (!dock_hover && !dock_keyboard && !dock_menu) gtk_widget_hide(dock_window);
    return G_SOURCE_REMOVE;
}

static void dock_queue_hide(void) {
    dock_stop_hide_timer();
    if (dock_delay && !dock_hover && !dock_keyboard && !dock_menu)
        dock_hide_timer = g_timeout_add(dock_delay, dock_hide, NULL);
}

static void dock_end_keyboard(void) {
    dock_keyboard = false;
    g_clear_pointer(&dock_pending_menu, g_free);
    g_clear_pointer(&dock_pending_event, gdk_event_free);
    gtk_layer_set_keyboard_mode(GTK_WINDOW(dock_window), GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
    gtk_window_set_focus(GTK_WINDOW(dock_window), NULL);
    dock_queue_hide();
}

static void dock_launch(struct dock_item *item, const char *action) {
    GError *error = NULL;
    GdkAppLaunchContext *context = gdk_display_get_app_launch_context(gdk_display_get_default());
    if (action && item->info) g_desktop_app_info_launch_action(item->info, action, G_APP_LAUNCH_CONTEXT(context));
    else if (item->pin) {
        if (!g_spawn_async(NULL, item->pin->command, NULL, G_SPAWN_SEARCH_PATH, NULL, NULL, NULL, &error))
            g_warning("Cannot launch %s: %s", item->name, error->message);
    } else if (item->info && !g_app_info_launch(G_APP_INFO(item->info), NULL, G_APP_LAUNCH_CONTEXT(context), &error))
        g_warning("Cannot launch %s: %s", item->name, error->message);
    g_clear_error(&error);
    g_object_unref(context);
}

static void dock_app_action(struct dock_item *item, const char *command) {
    GPtrArray *arguments = g_ptr_array_new();
    g_ptr_array_add(arguments, "aqua-windows");
    g_ptr_array_add(arguments, (gpointer)command);
    for (guint i = 0; i < item->ids->len; ++i) {
        struct window *w = dock_find_window(g_array_index(item->ids, uint64_t, i));
        bool duplicate = false;
        for (guint j = 2; w && w->app_id && j < arguments->len; ++j)
            if (!strcmp(w->app_id, g_ptr_array_index(arguments, j))) duplicate = true;
        if (w && w->app_id && *w->app_id && !duplicate)
            g_ptr_array_add(arguments, w->app_id);
    }
    if (arguments->len > 2) {
        /* Let the window service own Hide/restore history. An explicit target
         * that disappeared returns 5, never applies to the previous focus. */
        dock_mode = false;
        int status = remote_command((int)arguments->len, (char **)arguments->pdata);
        if (status < 0) execute((int)arguments->len, (char **)arguments->pdata, stdout);
        dock_mode = true;
    } else {
        struct window *w = dock_representative(item);
        if (w) {
            if (!strcmp(command, "focus-app")) activate_window(w, false);
            else if (!strcmp(command, "hide-app")) zwlr_foreign_toplevel_handle_v1_set_minimized(w->handle);
            else if (!strcmp(command, "close-app")) zwlr_foreign_toplevel_handle_v1_close(w->handle);
        }
    }
    g_ptr_array_unref(arguments);
    wl_display_flush(display);
}

static void dock_activate(GtkButton *button, gpointer data) {
    struct dock_item *item = data;
    dock_end_keyboard();
    if (item->ids->len) dock_app_action(item, "focus-app");
    else dock_launch(item, NULL);
}

struct dock_menu_action { char *key, *command, *desktop_action; uint64_t id; };

static void dock_free_menu_action(gpointer data, GClosure *closure) {
    struct dock_menu_action *action = data;
    g_free(action->key);
    g_free(action->command);
    g_free(action->desktop_action);
    g_free(action);
}

static void dock_menu_activate(GtkMenuItem *widget, gpointer data) {
    struct dock_menu_action *action = data;
    struct dock_item *item = dock_find_item(action->key);
    struct window *w = dock_find_window(action->id);
    if (!item) return;
    dock_end_keyboard();
    if (!strcmp(action->command, "open")) dock_launch(item, action->desktop_action);
    else if (!action->id) dock_app_action(item, action->command);
    else if (w) {
        if (!strcmp(action->command, "focus")) activate_window(w, false);
        else if (!strcmp(action->command, "close")) zwlr_foreign_toplevel_handle_v1_close(w->handle);
        else if (!strcmp(action->command, "minimize")) {
            if (w->minimized) activate_window(w, false);
            else zwlr_foreign_toplevel_handle_v1_set_minimized(w->handle);
        } else if (!strcmp(action->command, "zoom")) {
            if (w->maximized) zwlr_foreign_toplevel_handle_v1_unset_maximized(w->handle);
            else zwlr_foreign_toplevel_handle_v1_set_maximized(w->handle);
        }
        wl_display_flush(display);
    }
}

static void dock_menu_add(struct dock_item *item, const char *label, const char *command,
                          uint64_t id, const char *desktop_action) {
    GtkWidget *entry = gtk_menu_item_new_with_label(label);
    struct dock_menu_action *action = g_new0(struct dock_menu_action, 1);
    action->key = g_strdup(item->key);
    action->command = g_strdup(command);
    action->desktop_action = g_strdup(desktop_action);
    action->id = id;
    g_signal_connect_data(entry, "activate", G_CALLBACK(dock_menu_activate), action, dock_free_menu_action, 0);
    gtk_menu_shell_append(GTK_MENU_SHELL(dock_menu), entry);
}

static void dock_menu_separator(void) {
    gtk_menu_shell_append(GTK_MENU_SHELL(dock_menu), gtk_separator_menu_item_new());
}

static void dock_menu_closed(GtkMenuShell *menu, gpointer data) {
    /* Defer destruction until GtkMenu has dispatched its selected action. */
    dock_end_keyboard();
    dock_changed();
}

static gboolean dock_menu_key(GtkWidget *widget, GdkEventKey *event, gpointer data) {
    GPtrArray *entries = g_ptr_array_new();
    GList *children = gtk_container_get_children(GTK_CONTAINER(dock_menu));
    GtkWidget *selected = gtk_menu_shell_get_selected_item(GTK_MENU_SHELL(dock_menu));
    guint index = 0;
    for (GList *p = children; p; p = p->next) {
        if (GTK_IS_SEPARATOR_MENU_ITEM(p->data)) continue;
        if (p->data == selected) index = entries->len;
        g_ptr_array_add(entries, p->data);
    }
    g_list_free(children);
    bool handled = true;
    if (event->keyval == GDK_KEY_Escape) gtk_menu_shell_deactivate(GTK_MENU_SHELL(dock_menu));
    else if (entries->len) {
        if (event->keyval == GDK_KEY_Home) index = 0;
        else if (event->keyval == GDK_KEY_End) index = entries->len - 1;
        else if (event->keyval == GDK_KEY_Down) index = selected ? (index + 1) % entries->len : 0;
        else if (event->keyval == GDK_KEY_Up) index = selected ? (index + entries->len - 1) % entries->len : entries->len - 1;
        else if (event->keyval == GDK_KEY_Return || event->keyval == GDK_KEY_KP_Enter)
            gtk_menu_shell_activate_item(GTK_MENU_SHELL(dock_menu), g_ptr_array_index(entries, index), TRUE);
        else handled = false;
        if (handled && dock_menu && gtk_widget_get_visible(dock_menu))
            gtk_menu_shell_select_item(GTK_MENU_SHELL(dock_menu), g_ptr_array_index(entries, index));
    }
    g_ptr_array_unref(entries);
    return handled;
}

static void dock_open_menu(struct dock_item *item, const GdkEvent *event) {
    if (dock_menu) return;
    dock_stop_hide_timer();
    gtk_layer_set_keyboard_mode(GTK_WINDOW(dock_window), GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE);
    /* Do not create GTK's popup grab while the layer still lacks keyboard
     * focus: that produces a permanently pointer-only GtkMenu on Wayland. */
    if (!gtk_window_has_toplevel_focus(GTK_WINDOW(dock_window))) {
        g_free(dock_pending_menu);
        if (dock_pending_event) gdk_event_free(dock_pending_event);
        dock_pending_menu = g_strdup(item->key);
        dock_pending_event = gdk_event_copy(event);
        return;
    }
    dock_menu = gtk_menu_new();
    gtk_style_context_add_class(gtk_widget_get_style_context(dock_menu), "aqua-dock-menu");
    gtk_menu_attach_to_widget(GTK_MENU(dock_menu), dock_window, NULL);
    struct window *target = dock_representative(item);
    for (guint i = 0; i < item->ids->len; ++i) {
        struct window *w = dock_find_window(g_array_index(item->ids, uint64_t, i));
        if (!w) continue;
        char *label = g_strdup_printf("%s%s", w->active ? "✓  " : w->minimized ? "−  " : "", w->title && *w->title ? w->title : item->name);
        dock_menu_add(item, label, "focus", w->id, NULL);
        g_free(label);
    }
    if (target) dock_menu_separator();
    if (item->pin || item->info) dock_menu_add(item, "Open", "open", 0, NULL);
    const char *const *actions = item->info ? g_desktop_app_info_list_actions(item->info) : NULL;
    for (guint i = 0; actions && actions[i]; ++i) {
        char *name = g_desktop_app_info_get_action_name(item->info, actions[i]);
        dock_menu_add(item, name, "open", 0, actions[i]);
        g_free(name);
    }
    if (target) {
        dock_menu_add(item, target->minimized ? "Restore Window" : "Minimize Window", "minimize", target->id, NULL);
        dock_menu_add(item, target->maximized ? "Unzoom Window" : "Zoom Window", "zoom", target->id, NULL);
        dock_menu_add(item, "Close Window", "close", target->id, NULL);
        dock_menu_separator();
        dock_menu_add(item, "Hide", "hide-app", 0, NULL);
        if (target->app_id && *target->app_id) dock_menu_add(item, "Hide Others", "hide-others", 0, NULL);
        dock_menu_add(item, "Quit", "close-app", 0, NULL);
    }
    g_signal_connect(dock_menu, "deactivate", G_CALLBACK(dock_menu_closed), NULL);
    g_signal_connect(dock_menu, "key-press-event", G_CALLBACK(dock_menu_key), NULL);
    gtk_widget_show_all(dock_menu);
    gtk_menu_popup_at_widget(GTK_MENU(dock_menu), item->button, GDK_GRAVITY_NORTH, GDK_GRAVITY_SOUTH, event);
}

static gboolean dock_focus_pending(gpointer data) {
    if (dock_pending_menu) {
        char *key = g_steal_pointer(&dock_pending_menu);
        GdkEvent *trigger = g_steal_pointer(&dock_pending_event);
        struct dock_item *item = dock_find_item(key);
        if (item) dock_open_menu(item, trigger);
        else dock_end_keyboard();
        g_free(key);
        gdk_event_free(trigger);
    }
    return G_SOURCE_REMOVE;
}

static gboolean dock_focus_in(GtkWidget *widget, GdkEventFocus *event, gpointer data) {
    if (dock_pending_menu) g_idle_add(dock_focus_pending, NULL);
    return FALSE;
}

static gboolean dock_button_press(GtkWidget *widget, GdkEventButton *event, gpointer data) {
    if (event->button == 3) { dock_open_menu(data, (GdkEvent *)event); return TRUE; }
    if (event->button == 1) dock_pressed = true;
    return FALSE;
}

static gboolean dock_button_release(GtkWidget *widget, GdkEventButton *event, gpointer data) {
    if (event->button == 1) { dock_pressed = false; dock_changed(); }
    return FALSE;
}

static void dock_select(guint index) {
    if (!dock_items->len) return;
    dock_selected = index % dock_items->len;
    struct dock_item *item = g_ptr_array_index(dock_items, dock_selected);
    gtk_widget_grab_focus(item->button);
    GtkAllocation allocation;
    gtk_widget_get_allocation(item->button, &allocation);
    gtk_adjustment_clamp_page(gtk_scrolled_window_get_hadjustment(GTK_SCROLLED_WINDOW(dock_scroll)),
                             allocation.x, allocation.x + allocation.width);
}

static gboolean dock_key(GtkWidget *widget, GdkEventKey *event, gpointer data) {
    /* GTK3 may create the popup grab before labwc commits our temporary layer
     * keyboard mode. In that case keys arrive on the parent, not the popup. */
    if (dock_menu && gtk_widget_get_visible(dock_menu))
        return dock_menu_key(dock_menu, event, NULL);
    if (event->keyval == GDK_KEY_Escape) dock_end_keyboard();
    else if (event->keyval == GDK_KEY_Left || event->keyval == GDK_KEY_ISO_Left_Tab)
        dock_select(dock_selected + dock_items->len - 1);
    else if (event->keyval == GDK_KEY_Right || event->keyval == GDK_KEY_Tab) dock_select(dock_selected + 1);
    else if (event->keyval == GDK_KEY_Home) dock_select(0);
    else if (event->keyval == GDK_KEY_End) dock_select(dock_items->len - 1);
    else if (dock_items->len && (event->keyval == GDK_KEY_Return || event->keyval == GDK_KEY_KP_Enter))
        dock_activate(NULL, g_ptr_array_index(dock_items, dock_selected));
    else if (dock_items->len && (event->keyval == GDK_KEY_Up || event->keyval == GDK_KEY_space ||
             event->keyval == GDK_KEY_Menu || (event->keyval == GDK_KEY_F10 && (event->state & GDK_SHIFT_MASK))))
        dock_open_menu(g_ptr_array_index(dock_items, dock_selected), (GdkEvent *)event);
    else return FALSE;
    return TRUE;
}

static gboolean dock_crossing(GtkWidget *widget, GdkEventCrossing *event, gpointer data) {
    if (event->detail == GDK_NOTIFY_INFERIOR) return FALSE;
    dock_hover = event->type == GDK_ENTER_NOTIFY;
    if (dock_hover) {
        dock_stop_hide_timer();
        gtk_widget_show(dock_window);
    } else dock_queue_hide();
    return FALSE;
}

static GdkRectangle dock_geometry(void) {
    GdkDisplay *gdk = gdk_display_get_default();
    GdkMonitor *monitor = gdk_display_get_primary_monitor(gdk);
    if (!monitor) monitor = gdk_display_get_monitor(gdk, 0);
    GdkRectangle geometry = { 0, 0, 1280, 720 };
    if (monitor) {
        gdk_monitor_get_geometry(monitor, &geometry);
        gtk_layer_set_monitor(GTK_WINDOW(dock_window), monitor);
        if (dock_sensor) gtk_layer_set_monitor(GTK_WINDOW(dock_sensor), monitor);
    }
    return geometry;
}

static void dock_update_item(struct dock_item *item) {
    GtkStyleContext *style = gtk_widget_get_style_context(item->button);
    if (item->active) gtk_style_context_add_class(style, "active");
    else gtk_style_context_remove_class(style, "active");
    gtk_label_set_text(GTK_LABEL(item->dot), item->ids->len ? "●" : " ");
    char *tooltip = item->ids->len ? g_strdup_printf("%s · %u window%s", item->name, item->ids->len, item->ids->len == 1 ? "" : "s") : g_strdup(item->name);
    char *previous = gtk_widget_get_tooltip_text(item->button);
    if (g_strcmp0(previous, tooltip)) gtk_widget_set_tooltip_text(item->button, tooltip);
    g_free(previous);
    g_free(tooltip);
}

static gboolean dock_render(gpointer data) {
    dock_idle = 0;
    if (!dock_window) return G_SOURCE_REMOVE;
    if (dock_pressed) return G_SOURCE_REMOVE;
    if (dock_menu) {
        if (gtk_widget_get_visible(dock_menu)) return G_SOURCE_REMOVE;
        gtk_widget_destroy(dock_menu);
        dock_menu = NULL;
        dock_queue_hide();
    }
    char *selected = dock_items && dock_selected < dock_items->len
        ? g_strdup(((struct dock_item *)g_ptr_array_index(dock_items, dock_selected))->key) : NULL;
    GPtrArray *previous = dock_items;
    dock_items = g_ptr_array_new_with_free_func(dock_free_item);
    for (guint i = 0; i < dock_pins->len; ++i) {
        struct dock_pin *pin = g_ptr_array_index(dock_pins, i);
        if (dock_rebuild) {
            g_clear_object(&pin->info);
            pin->info = desktop_info(pin->executable);
        }
        char *key = g_strdup_printf("pin:%u", i);
        struct dock_item *item = dock_new_item(key, pin, NULL);
        if (pin->info) item->info = g_object_ref(pin->info);
        g_ptr_array_add(dock_items, item);
        g_free(key);
    }
    for (struct window *w = windows; w; w = w->next) {
        if (!w->handle) continue;
        GDesktopAppInfo *info = desktop_info(w->app_id);
        struct dock_item *item = NULL;
        for (guint i = 0; i < dock_pins->len; ++i)
            if (dock_pin_matches(g_ptr_array_index(dock_pins, i), w, info)) { item = g_ptr_array_index(dock_items, i); break; }
        if (!item) {
            char *key = w->app_id && *w->app_id ? g_strconcat("app:", w->app_id, NULL)
                : g_strdup_printf("window:%" PRIu64, w->id);
            item = dock_find_item(key);
            if (!item) { item = dock_new_item(key, NULL, w); g_ptr_array_add(dock_items, item); }
            g_free(key);
        }
        if (!item->info && info) item->info = g_object_ref(info);
        g_clear_object(&info);
        item->active |= w->active;
        g_array_append_val(item->ids, w->id);
    }
    /* Keep live buttons through focus/minimize/title updates. Replacing a
     * GtkButton between press and release swallows real clicks and loses focus. */
    bool unchanged = !dock_rebuild && previous->len == dock_items->len;
    dock_rebuild = false;
    for (guint i = 0; unchanged && i < dock_items->len; ++i) {
        struct dock_item *old = g_ptr_array_index(previous, i), *fresh = g_ptr_array_index(dock_items, i);
        unchanged = !strcmp(old->key, fresh->key) && !strcmp(old->name, fresh->name);
    }
    if (unchanged) {
        for (guint i = 0; i < dock_items->len; ++i) {
            struct dock_item *old = g_ptr_array_index(previous, i), *fresh = g_ptr_array_index(dock_items, i);
            GArray *ids = old->ids;
            old->ids = fresh->ids;
            fresh->ids = ids;
            g_set_object(&old->info, fresh->info);
            old->active = fresh->active;
            dock_update_item(old);
        }
        g_ptr_array_unref(dock_items);
        dock_items = previous;
        g_free(selected);
        return G_SOURCE_REMOVE;
    }
    GList *children = gtk_container_get_children(GTK_CONTAINER(dock_box));
    for (GList *p = children; p; p = p->next) gtk_widget_destroy(p->data);
    g_list_free(children);
    g_ptr_array_unref(previous);
    dock_selected = 0;
    for (guint i = 0; i < dock_items->len; ++i) {
        struct dock_item *item = g_ptr_array_index(dock_items, i);
        if (i == dock_pins->len) {
            GtkWidget *separator = gtk_separator_new(GTK_ORIENTATION_VERTICAL);
            gtk_style_context_add_class(gtk_widget_get_style_context(separator), "dock-divider");
            gtk_box_pack_start(GTK_BOX(dock_box), separator, FALSE, FALSE, 0);
        }
        item->button = gtk_button_new();
        GtkStyleContext *style = gtk_widget_get_style_context(item->button);
        gtk_style_context_add_class(style, "dock-app");
        GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 3);
        GIcon *icon = item->pin ? g_icon_new_for_string(item->pin->icon, NULL)
            : item->info && g_app_info_get_icon(G_APP_INFO(item->info)) ? g_object_ref(g_app_info_get_icon(G_APP_INFO(item->info))) : NULL;
        GtkWidget *image = app_icon(icon, item->pin ? item->pin->icon : item->name, dock_icon_size, dock_window);
        g_clear_object(&icon);
        gtk_box_pack_start(GTK_BOX(box), image, FALSE, FALSE, 0);
        item->dot = gtk_label_new(NULL);
        gtk_style_context_add_class(gtk_widget_get_style_context(item->dot), "running-dot");
        gtk_box_pack_start(GTK_BOX(box), item->dot, FALSE, FALSE, 0);
        gtk_container_add(GTK_CONTAINER(item->button), box);
        dock_update_item(item);
        atk_object_set_name(gtk_widget_get_accessible(item->button), item->name);
        g_signal_connect(item->button, "clicked", G_CALLBACK(dock_activate), item);
        g_signal_connect(item->button, "button-press-event", G_CALLBACK(dock_button_press), item);
        g_signal_connect(item->button, "button-release-event", G_CALLBACK(dock_button_release), item);
        gtk_box_pack_start(GTK_BOX(dock_box), item->button, FALSE, FALSE, 0);
        if (selected && !strcmp(selected, item->key)) dock_selected = i;
    }
    g_free(selected);
    GdkRectangle geometry = dock_geometry();
    /* A real scroll viewport bounds large app sets, including small outputs. */
    gtk_widget_show_all(dock_box);
    int natural;
    gtk_widget_get_preferred_width(dock_box, NULL, &natural);
    int width = MIN(natural, MAX(80, geometry.width - 84));
    gtk_widget_set_size_request(dock_scroll, width, -1);
    gtk_window_resize(GTK_WINDOW(dock_window), width + 20, 1);
    if (dock_keyboard) dock_select(dock_selected);
    return G_SOURCE_REMOVE;
}

static void dock_changed(void) {
    if (!dock_idle) dock_idle = g_idle_add(dock_render, NULL);
}

static void dock_invalidate(void) {
    dock_rebuild = true;
    dock_changed();
}

static void dock_monitor_changed(GdkDisplay *gdk, GdkMonitor *monitor, gpointer data) { dock_invalidate(); }

static void dock_scale_changed(GObject *object, GParamSpec *property, gpointer data) { dock_invalidate(); }

static int dock_execute(const char *command, FILE *stream) {
    if (!strcmp(command, "dock-focus")) {
        dock_keyboard = true;
        dock_stop_hide_timer();
        gtk_layer_set_keyboard_mode(GTK_WINDOW(dock_window), GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE);
        gtk_widget_show(dock_window);
        dock_select(dock_selected);
    } else if (!strcmp(command, "dock-state")) {
        GdkRectangle geometry = dock_geometry();
        int width, height;
        gtk_window_get_size(GTK_WINDOW(dock_window), &width, &height);
        bool allocated = true;
        for (guint i = 0; i < dock_items->len; ++i)
            if (gtk_widget_get_allocated_width(((struct dock_item *)g_ptr_array_index(dock_items, i))->button) <= 1) allocated = false;
        fprintf(stream, "{\"visible\":%s,\"keyboard\":%s,\"focused\":%s,\"selected\":%u,\"layoutReady\":%s,\"items\":[",
                gtk_widget_get_mapped(dock_window) ? "true" : "false", dock_keyboard ? "true" : "false",
                gtk_window_has_toplevel_focus(GTK_WINDOW(dock_window)) ? "true" : "false", dock_selected, allocated ? "true" : "false");
        for (guint i = 0; i < dock_items->len; ++i) {
            struct dock_item *item = g_ptr_array_index(dock_items, i);
            int x = 0, y = 0;
            GtkAllocation allocation;
            gtk_widget_get_allocation(item->button, &allocation);
            gtk_widget_translate_coordinates(item->button, dock_window, 0, 0, &x, &y);
            fprintf(stream, "%s{\"key\":", i ? "," : ""); json_string(stream, item->key);
            fputs(",\"name\":", stream); json_string(stream, item->name);
            fprintf(stream, ",\"pinned\":%s,\"windows\":%u,\"active\":%s,\"x\":%d,\"y\":%d}",
                    item->pin ? "true" : "false", item->ids->len, item->active ? "true" : "false",
                    geometry.x + (geometry.width - width) / 2 + x + allocation.width / 2,
                    geometry.y + geometry.height - height - 8 + y + allocation.height / 2);
        }
        fputs("],\"menu\":[", stream);
        if (dock_menu && gtk_widget_get_visible(dock_menu)) {
            GList *entries = gtk_container_get_children(GTK_CONTAINER(dock_menu));
            bool first = true;
            for (GList *p = entries; p; p = p->next) {
                if (GTK_IS_SEPARATOR_MENU_ITEM(p->data)) continue;
                if (!first) fputc(',', stream);
                first = false;
                json_string(stream, gtk_menu_item_get_label(GTK_MENU_ITEM(p->data)));
            }
            g_list_free(entries);
        }
        fputs("]}\n", stream);
    } else return 2;
    return 0;
}

static char **dock_json_strings(JsonObject *object, const char *member) {
    JsonArray *array = json_object_get_array_member(object, member);
    if (!array) fail("invalid dock string array");
    guint length = json_array_get_length(array);
    char **result = g_new0(char *, length + 1);
    for (guint i = 0; i < length; ++i) {
        const char *value = json_array_get_string_element(array, i);
        if (!value) fail("invalid dock string");
        result[i] = g_strdup(value);
    }
    return result;
}

static int run_dock(int argc, char **argv) {
    if (g_strcmp0(getenv("XDG_CURRENT_DESKTOP"), "aqua")) fail("dock is restricted to Aqua sessions");
    dock_mode = true;
    char *path;
    int lock;
    GSocketService *service = start_control(&path, &lock);
    gtk_init(&argc, &argv);
    GdkDisplay *gdk = gdk_display_get_default();
    if (!GDK_IS_WAYLAND_DISPLAY(gdk)) fail("Wayland is required");
    g_object_set(gtk_settings_get_default(), "gtk-icon-theme-name", "Aqua", "gtk-tooltip-timeout", 250, NULL);
    refresh_desktop_apps(NULL, NULL);
    g_signal_connect(g_app_info_monitor_get(), "changed", G_CALLBACK(refresh_desktop_apps), NULL);
    const char *config = getenv("AQUA_CONFIG_DIR");
    if (!config) fail("AQUA_CONFIG_DIR is required");
    char *config_path = g_build_filename(config, "dock.json", NULL);
    JsonParser *parser = json_parser_new();
    if (!json_parser_load_from_file(parser, config_path, NULL)) fail("cannot load dock configuration");
    g_free(config_path);
    JsonObject *object = json_node_get_object(json_parser_get_root(parser));
    if (!object) fail("invalid dock configuration");
    dock_icon_size = (int)json_object_get_int_member(object, "iconSize");
    gint64 delay = json_object_get_int_member(object, "hideDelay");
    if (dock_icon_size < 24 || dock_icon_size > 64 || delay < 0 || delay > G_MAXUINT) fail("invalid dock dimensions/delay");
    dock_delay = (guint)delay;
    dock_pins = g_ptr_array_new();
    dock_items = g_ptr_array_new_with_free_func(dock_free_item);
    JsonArray *pins = json_object_get_array_member(object, "pins");
    if (!pins) fail("invalid dock pins");
    for (guint i = 0; i < json_array_get_length(pins); ++i) {
        JsonObject *pin = json_array_get_object_element(pins, i);
        if (!pin) fail("invalid dock pin");
        struct dock_pin *entry = g_new0(struct dock_pin, 1);
        entry->name = g_strdup(json_object_get_string_member(pin, "name"));
        entry->icon = g_strdup(json_object_get_string_member(pin, "icon"));
        entry->command = dock_json_strings(pin, "command");
        entry->aliases = dock_json_strings(pin, "appIds");
        if (!entry->name || !entry->icon || !entry->command[0] || !*entry->command[0]) fail("invalid dock pin fields");
        entry->executable = g_path_get_basename(entry->command[0]);
        entry->info = desktop_info(entry->executable);
        g_ptr_array_add(dock_pins, entry);
    }
    g_object_unref(parser);
    dock_window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_widget_set_name(dock_window, "aqua-dock");
    gtk_layer_init_for_window(GTK_WINDOW(dock_window));
    gtk_layer_set_namespace(GTK_WINDOW(dock_window), "aqua-dock");
    gtk_layer_set_layer(GTK_WINDOW(dock_window), GTK_LAYER_SHELL_LAYER_TOP);
    gtk_layer_set_anchor(GTK_WINDOW(dock_window), GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
    gtk_layer_set_margin(GTK_WINDOW(dock_window), GTK_LAYER_SHELL_EDGE_BOTTOM, 8);
    if (!dock_delay) gtk_layer_auto_exclusive_zone_enable(GTK_WINDOW(dock_window));
    GdkVisual *visual = gdk_screen_get_rgba_visual(gtk_widget_get_screen(dock_window));
    if (visual) gtk_widget_set_visual(dock_window, visual);
    dock_scroll = gtk_scrolled_window_new(NULL, NULL);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(dock_scroll), GTK_POLICY_AUTOMATIC, GTK_POLICY_NEVER);
    dock_box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 2);
    gtk_container_add(GTK_CONTAINER(dock_scroll), dock_box);
    GtkWidget *frame = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_style_context_add_class(gtk_widget_get_style_context(frame), "dock-glass");
    gtk_box_pack_start(GTK_BOX(frame), dock_scroll, TRUE, TRUE, 0);
    gtk_container_add(GTK_CONTAINER(dock_window), frame);
    gtk_widget_add_events(dock_window, GDK_ENTER_NOTIFY_MASK | GDK_LEAVE_NOTIFY_MASK);
    g_signal_connect(dock_window, "enter-notify-event", G_CALLBACK(dock_crossing), NULL);
    g_signal_connect(dock_window, "leave-notify-event", G_CALLBACK(dock_crossing), NULL);
    g_signal_connect(dock_window, "key-press-event", G_CALLBACK(dock_key), NULL);
    g_signal_connect(dock_window, "focus-in-event", G_CALLBACK(dock_focus_in), NULL);
    g_signal_connect(dock_window, "notify::scale-factor", G_CALLBACK(dock_scale_changed), NULL);
    g_signal_connect(gdk, "monitor-added", G_CALLBACK(dock_monitor_changed), NULL);
    g_signal_connect(gdk, "monitor-removed", G_CALLBACK(dock_monitor_changed), NULL);
    if (dock_delay) {
        dock_sensor = gtk_window_new(GTK_WINDOW_TOPLEVEL);
        gtk_widget_set_name(dock_sensor, "aqua-dock-sensor");
        if (visual) gtk_widget_set_visual(dock_sensor, visual);
        gtk_layer_init_for_window(GTK_WINDOW(dock_sensor));
        gtk_layer_set_namespace(GTK_WINDOW(dock_sensor), "aqua-dock-sensor");
        gtk_layer_set_layer(GTK_WINDOW(dock_sensor), GTK_LAYER_SHELL_LAYER_TOP);
        gtk_layer_set_anchor(GTK_WINDOW(dock_sensor), GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
        gtk_widget_set_size_request(dock_sensor, 240, 2);
        gtk_window_set_default_size(GTK_WINDOW(dock_sensor), 240, 2);
        gtk_widget_add_events(dock_sensor, GDK_ENTER_NOTIFY_MASK | GDK_LEAVE_NOTIFY_MASK);
        g_signal_connect(dock_sensor, "enter-notify-event", G_CALLBACK(dock_crossing), NULL);
        g_signal_connect(dock_sensor, "leave-notify-event", G_CALLBACK(dock_crossing), NULL);
        gtk_widget_show(dock_sensor);
    }
    config_path = g_build_filename(config, "dock.css", NULL);
    GtkCssProvider *css = gtk_css_provider_new();
    if (!gtk_css_provider_load_from_path(css, config_path, NULL)) fail("cannot load dock style");
    gtk_style_context_add_provider_for_screen(gdk_display_get_default_screen(gdk), GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    g_free(config_path);
    display = gdk_wayland_display_get_wl_display(gdk);
    backend_init();
    dock_geometry();
    dock_render(NULL);
    gtk_widget_show_all(dock_window);
    dock_queue_hide();
    sd_notify(0, "READY=1");
    gtk_main();
    g_object_unref(service);
    unlink(path);
    g_free(path);
    close(lock);
    return 0;
}
