#include "my_application.h"
#include "deadline_snapshot_store.h"
#include "uni_auth_window.h"

#include <cstring>

#include <flutter_linux/flutter_linux.h>
#include <libsoup/soup.h>
#include <webkit2/webkit2.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* deadline_channel;
  FlMethodChannel* elrc_media_channel;
  FlMethodChannel* player_channel;
  FlMethodChannel* pip_channel;
  gboolean player_active;
  gboolean player_owns_fullscreen;
  gboolean pending_deadlines;
  UniAuthWindow* uni_auth_window;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void deadline_call(FlMethodChannel* /*channel*/, FlMethodCall* call, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_str_equal(method, "consumePendingRoute")) {
    g_autoptr(FlValue) value = fl_value_new_bool(self->pending_deadlines);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else if (g_str_equal(method, "acknowledgePendingRoute")) {
    self->pending_deadlines = FALSE;
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_str_equal(method, "publish") || g_str_equal(method, "clear")) {
    g_autoptr(GError) error = nullptr;
    FlValue* args = fl_method_call_get_args(call);
    gboolean ok;
    if (g_str_equal(method, "clear")) ok = deadline_snapshot_clear(&error);
    else ok = deadline_snapshot_write(
        args && fl_value_get_type(args) == FL_VALUE_TYPE_STRING ? fl_value_get_string(args) : nullptr,
        &error);
    response = ok ? FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr))
                  : FL_METHOD_RESPONSE(fl_method_error_response_new("DEADLINE_WIDGET_STORAGE_UNAVAILABLE",
                        error ? error->message : "Invalid snapshot", nullptr));
  } else response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  fl_method_call_respond(call, response, nullptr);
}

namespace {

// Mini playback uses the main Flutter surface so a second engine never needs
// access to a media URL. On Wayland size and stacking are compositor requests.
struct PlayerWindow {
  GtkWindow* host = nullptr;
  gboolean mini = FALSE;
  gboolean maximized = FALSE;
  gboolean above = FALSE;
  gint width = 1280;
  gint height = 720;
  gint x = 0;
  gint y = 0;
};

void player_pip_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* window = static_cast<PlayerWindow*>(data);
  auto* host = window->host;
  const auto* method = fl_method_call_get_name(call);
  auto* surface = host ? gtk_widget_get_window(GTK_WIDGET(host)) : nullptr;
  gboolean ok = surface != nullptr;
  if (g_str_equal(method, "enter")) {
    if (ok && !window->mini) {
      const auto state = gdk_window_get_state(surface);
      if (state & GDK_WINDOW_STATE_FULLSCREEN) {
        ok = FALSE;
      } else {
        window->mini = TRUE;
        window->maximized = (state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
        window->above = (state & GDK_WINDOW_STATE_ABOVE) != 0;
        if (window->maximized) gtk_window_unmaximize(host);
        gtk_window_set_keep_above(host, TRUE);
        gtk_window_resize(host, 416, 234);
      }
    }
  } else if (g_str_equal(method, "exit") || g_str_equal(method, "dispose")) {
    if (ok && window->mini) {
      window->mini = FALSE;
      gtk_window_set_keep_above(host, window->above);
      gtk_window_resize(host, window->width, window->height);
      gtk_window_move(host, window->x, window->y);
      if (window->maximized) gtk_window_maximize(host);
    }
  } else if (!g_str_equal(method, "supported")) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_bool(ok);
  fl_method_call_respond_success(call, value, nullptr);
}

void configure_player_pip(MyApplication* app, GtkWindow* host, FlView* view,
                          FlStandardMethodCodec* codec) {
  g_clear_object(&app->pip_channel);
  app->pip_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "techpie/player_pip", FL_METHOD_CODEC(codec));
  auto* window = new PlayerWindow{host};
  g_object_add_weak_pointer(G_OBJECT(host), reinterpret_cast<gpointer*>(&window->host));
  g_signal_connect(
      host, "configure-event",
      G_CALLBACK(+[](GtkWidget* widget, GdkEventConfigure*, gpointer data) -> gboolean {
        auto* info = static_cast<PlayerWindow*>(data);
        auto* surface = gtk_widget_get_window(widget);
        if (!info->mini && surface &&
            !(gdk_window_get_state(surface) &
              (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN |
               GDK_WINDOW_STATE_ICONIFIED))) {
          gtk_window_get_size(info->host, &info->width, &info->height);
          gtk_window_get_position(info->host, &info->x, &info->y);
        }
        return FALSE;
      }), window);
  g_signal_connect(
      host, "window-state-event",
      G_CALLBACK(+[](GtkWidget*, GdkEventWindowState* event, gpointer data) -> gboolean {
        auto* info = static_cast<PlayerWindow*>(data);
        if (info->mini && (event->changed_mask & GDK_WINDOW_STATE_MAXIMIZED) &&
            !(event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED)) {
          gtk_window_resize(info->host, 416, 234);
        }
        return FALSE;
      }), window);
  fl_method_channel_set_method_call_handler(
      app->pip_channel, player_pip_call, window, [](gpointer data) {
        auto* info = static_cast<PlayerWindow*>(data);
        if (info->host) {
          g_signal_handlers_disconnect_by_data(info->host, info);
          g_object_remove_weak_pointer(G_OBJECT(info->host),
                                       reinterpret_cast<gpointer*>(&info->host));
        }
        delete info;
      });
}

constexpr char kIdsHost[] = "ids.shanghaitech.edu.cn";
constexpr char kElrcHost[] = "elrc.shanghaitech.edu.cn";
constexpr const char* kSessionHosts[] = {kElrcHost, kIdsHost};

struct ElrcSessionReset {
  FlMethodCall* call;
  GtkWidget* view;
  WebKitCookieManager* manager;
  guint host_index = 0;
  GList* cookies = nullptr;
};

void finish_elrc_reset(ElrcSessionReset* reset, const char* error = nullptr) {
  g_signal_handlers_disconnect_by_data(reset->view, reset);
  gtk_widget_destroy(reset->view);
  g_object_unref(reset->view);
  g_list_free_full(reset->cookies, [](gpointer cookie) {
    soup_cookie_free(static_cast<SoupCookie*>(cookie));
  });
  if (error) {
    fl_method_call_respond_error(reset->call, "ELRC_SESSION_RESET_FAILED", error,
                                 nullptr, nullptr);
  } else {
    fl_method_call_respond_success(reset->call, nullptr, nullptr);
  }
  g_object_unref(reset->call);
  delete reset;
}

void delete_next_elrc_cookie(ElrcSessionReset* reset);

void elrc_cookie_deleted(GObject* source, GAsyncResult* result, gpointer data) {
  auto* reset = static_cast<ElrcSessionReset*>(data);
  if (!webkit_cookie_manager_delete_cookie_finish(
          WEBKIT_COOKIE_MANAGER(source), result, nullptr)) {
    finish_elrc_reset(reset, "Cannot remove an ELRC session cookie");
    return;
  }
  delete_next_elrc_cookie(reset);
}

void delete_next_elrc_cookie(ElrcSessionReset* reset) {
  while (reset->cookies) {
    auto* entry = reset->cookies;
    auto* cookie = static_cast<SoupCookie*>(entry->data);
    reset->cookies = g_list_delete_link(reset->cookies, entry);
    const char* domain = soup_cookie_get_domain(cookie);
    if (domain && *domain == '.') ++domain;
    const bool is_session_cookie =
        domain && (g_str_equal(domain, kElrcHost) || g_str_equal(domain, kIdsHost));
    if (is_session_cookie) {
      webkit_cookie_manager_delete_cookie(reset->manager, cookie, nullptr,
                                          elrc_cookie_deleted, reset);
    }
    soup_cookie_free(cookie);
    if (is_session_cookie) return;
  }
  finish_elrc_reset(reset);
}

void elrc_reset_cookies_ready(GObject* source, GAsyncResult* result, gpointer data) {
  auto* reset = static_cast<ElrcSessionReset*>(data);
  g_autoptr(GError) error = nullptr;
  reset->cookies = webkit_cookie_manager_get_all_cookies_finish(
      WEBKIT_COOKIE_MANAGER(source), result, &error);
  if (error) {
    finish_elrc_reset(reset, "Cannot read ELRC session cookies");
    return;
  }
  delete_next_elrc_cookie(reset);
}

void load_elrc_reset_origin(ElrcSessionReset* reset) {
  g_autofree char* base_uri =
      g_strdup_printf("https://%s/", kSessionHosts[reset->host_index]);
  // The blank document gets just this origin's storage without a request to it.
  webkit_web_view_load_html(WEBKIT_WEB_VIEW(reset->view), "<!doctype html>", base_uri);
}

void elrc_origin_reset(GObject* source, GAsyncResult* result, gpointer data) {
  auto* reset = static_cast<ElrcSessionReset*>(data);
  g_autoptr(JSCValue) value = webkit_web_view_evaluate_javascript_finish(
      WEBKIT_WEB_VIEW(source), result, nullptr);
  if (!value || !jsc_value_is_boolean(value) || !jsc_value_to_boolean(value)) {
    finish_elrc_reset(reset, "Cannot clear ELRC origin storage");
    return;
  }
  if (++reset->host_index < G_N_ELEMENTS(kSessionHosts)) {
    load_elrc_reset_origin(reset);
  } else {
    webkit_cookie_manager_get_all_cookies(reset->manager, nullptr,
                                          elrc_reset_cookies_ready, reset);
  }
}

void elrc_reset_origin_loaded(WebKitWebView* view, WebKitLoadEvent event, gpointer data) {
  if (event != WEBKIT_LOAD_FINISHED) return;
  auto* reset = static_cast<ElrcSessionReset*>(data);
  g_autofree char* script = g_strdup_printf(
      "location.origin === 'https://%s' && (localStorage.clear(), true)",
      kSessionHosts[reset->host_index]);
  webkit_web_view_evaluate_javascript(view, script, -1, nullptr, nullptr, nullptr,
                                      elrc_origin_reset, reset);
}

gboolean elrc_reset_origin_failed(WebKitWebView*, WebKitLoadEvent, const char*,
                                  GError*, gpointer data) {
  finish_elrc_reset(static_cast<ElrcSessionReset*>(data), "Cannot open ELRC origin storage");
  return TRUE;
}

void elrc_ids_cookie_added(GObject* source, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  if (webkit_cookie_manager_add_cookie_finish(WEBKIT_COOKIE_MANAGER(source), result, nullptr)) {
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else {
    fl_method_call_respond_error(call, "ELRC_COOKIE_ERROR", "Cannot set IDS cookie",
                                 nullptr, nullptr);
  }
}

const gchar* elrc_cookie_arg(FlValue* args, const gchar* key) {
  FlValue* value = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
      ? fl_value_lookup_string(args, key)
      : nullptr;
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
      ? fl_value_get_string(value)
      : nullptr;
}

void elrc_set_ids_cookie(FlMethodCall* call, WebKitCookieManager* manager) {
  FlValue* args = fl_method_call_get_args(call);
  const gchar* name = elrc_cookie_arg(args, "name");
  const gchar* value = elrc_cookie_arg(args, "value");
  if (!name || !*name || std::strpbrk(name, " \t\r\n;=") ||
      !value || !*value || std::strpbrk(value, "\r\n;")) {
    fl_method_call_respond_error(call, "INVALID_IDS_COOKIE", "Expected an IDS cookie",
                                 nullptr, nullptr);
    return;
  }
  SoupCookie* cookie = soup_cookie_new(name, value, kIdsHost, "/", -1);
  soup_cookie_set_secure(cookie, TRUE);
  soup_cookie_set_http_only(cookie, TRUE);
  webkit_cookie_manager_add_cookie(manager, cookie, nullptr, elrc_ids_cookie_added,
                                   g_object_ref(call));
  soup_cookie_free(cookie);
}

void elrc_cookies_ready(GObject* source, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  g_autoptr(GError) error = nullptr;
  GList* cookies =
      webkit_cookie_manager_get_cookies_finish(WEBKIT_COOKIE_MANAGER(source), result, &error);
  if (error) {
    fl_method_call_respond_error(call, "ELRC_COOKIE_ERROR", "Cannot read ELRC session",
                                 nullptr, nullptr);
    return;
  }

  GString* header = g_string_new(nullptr);
  for (GList* item = cookies; item; item = item->next) {
    g_autofree gchar* value = soup_cookie_to_cookie_header(static_cast<SoupCookie*>(item->data));
    if (header->len > 0) g_string_append(header, "; ");
    g_string_append(header, value);
  }
  g_list_free_full(cookies, [](gpointer cookie) {
    soup_cookie_free(static_cast<SoupCookie*>(cookie));
  });
  g_autoptr(FlValue) value = header->len > 0 ? fl_value_new_string(header->str) : nullptr;
  g_string_free(header, TRUE);
  fl_method_call_respond_success(call, value, nullptr);
}

void elrc_media_call(FlMethodChannel* /*channel*/, FlMethodCall* call, gpointer /*data*/) {
  const gchar* method = fl_method_call_get_name(call);
  auto* context = webkit_web_context_get_default();
  if (g_str_equal(method, "clearSession")) {
    auto* view = GTK_WIDGET(g_object_ref_sink(webkit_web_view_new_with_context(context)));
    auto* reset = new ElrcSessionReset{FL_METHOD_CALL(g_object_ref(call)), view,
                                       webkit_web_context_get_cookie_manager(context)};
    g_signal_connect(view, "load-changed", G_CALLBACK(elrc_reset_origin_loaded), reset);
    g_signal_connect(view, "load-failed", G_CALLBACK(elrc_reset_origin_failed), reset);
    load_elrc_reset_origin(reset);
    return;
  }
  if (g_str_equal(method, "setIdsCookie")) {
    elrc_set_ids_cookie(call, webkit_web_context_get_cookie_manager(context));
    return;
  }
  if (!g_str_equal(method, "cookiesForUrl")) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  FlValue* args = fl_method_call_get_args(call);
  const gchar* url =
      args && fl_value_get_type(args) == FL_VALUE_TYPE_STRING ? fl_value_get_string(args) : nullptr;
  g_autoptr(GUri) uri = url ? g_uri_parse(url, G_URI_FLAGS_NONE, nullptr) : nullptr;
  if (!uri || g_strcmp0(g_uri_get_scheme(uri), "https") != 0 ||
      g_strcmp0(g_uri_get_host(uri), kElrcHost) != 0 ||
      (g_uri_get_port(uri) != -1 && g_uri_get_port(uri) != 443) ||
      g_uri_get_userinfo(uri) || g_uri_get_fragment(uri)) {
    fl_method_call_respond_error(call, "INVALID_ELRC_URL", "Expected an ELRC HTTPS URL",
                                 nullptr, nullptr);
    return;
  }
  WebKitCookieManager* manager = webkit_web_context_get_cookie_manager(context);
  webkit_cookie_manager_get_cookies(manager, url, nullptr, elrc_cookies_ready, g_object_ref(call));
}

}  // namespace

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* existing = gtk_application_get_active_window(GTK_APPLICATION(application));
  if (existing) {
    gtk_window_present(existing);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "TechPie");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "TechPie");
  }

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  if (self->deadline_channel) {
    fl_method_channel_set_method_call_handler(self->deadline_channel, nullptr, nullptr, nullptr);
  }
  g_clear_object(&self->deadline_channel);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->deadline_channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "techpie/deadline_widgets", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->deadline_channel, deadline_call, self, nullptr);
  g_clear_object(&self->elrc_media_channel);
  self->elrc_media_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "techpie/elrc_media", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->elrc_media_channel, elrc_media_call, nullptr, nullptr);
  g_clear_object(&self->player_channel);
  self->player_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "techpie/player_fullscreen", FL_METHOD_CODEC(codec));
  self->player_active = FALSE;
  self->player_owns_fullscreen = FALSE;
  configure_player_pip(self, window, view, codec);
  // A window manager shortcut can exit fullscreen without sending Flutter an
  // Escape key. Restore the inline player in that case as well.
  g_signal_connect_object(
      window, "window-state-event",
      G_CALLBACK(+[](GtkWidget*, GdkEventWindowState* event, gpointer data) -> gboolean {
        auto* app = MY_APPLICATION(data);
        if ((event->changed_mask & GDK_WINDOW_STATE_FULLSCREEN) &&
            !(event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN) && app->player_active) {
          app->player_active = FALSE;
          app->player_owns_fullscreen = FALSE;
          fl_method_channel_invoke_method(app->player_channel, "exited", nullptr,
                                          nullptr, nullptr, nullptr);
        }
        return FALSE;
      }), self, G_CONNECT_DEFAULT);
  fl_method_channel_set_method_call_handler(
      self->player_channel,
      [](FlMethodChannel*, FlMethodCall* call, gpointer data) {
        auto* app = MY_APPLICATION(data);
        auto* host = gtk_application_get_active_window(GTK_APPLICATION(app));
        const auto* method = fl_method_call_get_name(call);
        if (host && g_str_equal(method, "enter")) {
          app->player_active = TRUE;
          auto* surface = gtk_widget_get_window(GTK_WIDGET(host));
          if (surface && !(gdk_window_get_state(surface) & GDK_WINDOW_STATE_FULLSCREEN)) {
            app->player_owns_fullscreen = TRUE;
            gtk_window_fullscreen(host);
          }
        } else if (g_str_equal(method, "exit")) {
          app->player_active = FALSE;
          if (host && app->player_owns_fullscreen) gtk_window_unfullscreen(host);
          app->player_owns_fullscreen = FALSE;
        } else if (g_str_equal(method, "hasTouchScreen")) {
          GdkDisplay* display =
              host ? gtk_widget_get_display(GTK_WIDGET(host)) : gdk_display_get_default();
          GdkSeat* seat = display ? gdk_display_get_default_seat(display) : nullptr;
          GList* touches =
              seat ? gdk_seat_get_slaves(seat, GDK_SEAT_CAPABILITY_TOUCH) : nullptr;
          const gboolean has_touch = touches != nullptr;
          g_list_free(touches);
          g_autoptr(FlValue) value = fl_value_new_bool(has_touch);
          fl_method_call_respond_success(call, value, nullptr);
          return;
        } else {
          fl_method_call_respond_not_implemented(call, nullptr);
          return;
        }
        fl_method_call_respond_success(call, nullptr, nullptr);
      }, self, nullptr);
  delete self->uni_auth_window;
  self->uni_auth_window = new UniAuthWindow(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), window);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  for (guint i = 1; (*arguments)[i]; i++) {
    if (deadline_uri_valid((*arguments)[i])) {
      g_autoptr(GFile) file = g_file_new_for_uri((*arguments)[i]);
      GFile* files[] = {file};
      g_application_open(application, files, 1, "");
      *exit_status = 0;
      return TRUE;
    }
  }
  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

static void my_application_open(GApplication* application, GFile** files, gint count,
                                const gchar*) {
  MyApplication* self = MY_APPLICATION(application);
  gboolean accepted = FALSE;
  for (gint i = 0; i < count; i++) {
    g_autofree gchar* uri = g_file_get_uri(files[i]);
    if (deadline_uri_valid(uri)) accepted = TRUE;
  }
  if (!accepted) return;
  const gboolean running = self->deadline_channel &&
      gtk_application_get_active_window(GTK_APPLICATION(application));
  self->pending_deadlines = TRUE;
  g_application_activate(application);
  if (running)
    fl_method_channel_invoke_method(self->deadline_channel, "openDeadlines", nullptr,
                                  nullptr, nullptr, nullptr);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  delete self->uni_auth_window;
  self->uni_auth_window = nullptr;
  g_clear_object(&self->player_channel);
  g_clear_object(&self->pip_channel);
  if (self->deadline_channel) {
    fl_method_channel_set_method_call_handler(self->deadline_channel, nullptr, nullptr, nullptr);
  }
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->deadline_channel);
  g_clear_object(&self->elrc_media_channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_OPEN, nullptr));
}
