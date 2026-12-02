#include "my_application.h"

#include <errno.h>
#include <fcntl.h>
#include <linux/joystick.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "mpv/mpv_plugin.h"

// The player: on Wayland the video is a wl_subsurface stacked *below* this
// window, so the window needs an alpha channel and Flutter must not paint an
// opaque background over it. On X11 the player draws into a Flutter texture
// instead (mpv/vyse_texture_fallback.h), so the window stays as it was.
static bool enable_video_plane_transparency(GtkWindow* window, FlView* view) {
#ifdef GDK_WINDOWING_WAYLAND
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  if (!GDK_IS_WAYLAND_DISPLAY(display)) return false;
  GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual == nullptr) {
    g_warning("MPV video plane: no RGBA visual; the video plane would be hidden behind an opaque window");
    return false;
  }
  gtk_widget_set_visual(GTK_WIDGET(window), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  GdkRGBA transparent = {0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(view, &transparent);
  return true;
#else
  (void)window;
  (void)view;
  return false;
#endif
}

struct LinuxGamepadState {
  FlMethodChannel* channel = nullptr;
  GtkWindow* window = nullptr;
  int fds[4] = {-1, -1, -1, -1};
  char names[4][128] = {{0}};
  double stick_x[4] = {0, 0, 0, 0};
  double stick_y[4] = {0, 0, 0, 0};
  int hat_x[4] = {0, 0, 0, 0};
  int hat_y[4] = {0, 0, 0, 0};
  bool lt_down[4] = {false, false, false, false};
  bool rt_down[4] = {false, false, false, false};
  bool was_active = false;
  int scan_ticks = 120;
  guint timer_id = 0;
};

static void send_gamepad_button(FlMethodChannel* channel, const char* button, bool down) {
  if (!channel) return;
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "button", fl_value_new_string(button));
  fl_value_set_string_take(args, "down", fl_value_new_bool(down));
  fl_method_channel_invoke_method(channel, "event", args, nullptr, nullptr, nullptr);
}

static void send_gamepad_stick(FlMethodChannel* channel, double x, double y) {
  if (!channel) return;
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "x", fl_value_new_float(x));
  fl_value_set_string_take(args, "y", fl_value_new_float(y));
  fl_method_channel_invoke_method(channel, "stick", args, nullptr, nullptr, nullptr);
}

static void send_gamepad_connection(FlMethodChannel* channel, bool connected, const char* name) {
  if (!channel) return;
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "connected", fl_value_new_bool(connected));
  fl_value_set_string_take(args, "name", fl_value_new_string(name && name[0] ? name : "Game Controller"));
  fl_method_channel_invoke_method(channel, "connection", args, nullptr, nullptr, nullptr);
}

static gboolean poll_linux_gamepads(gpointer user_data) {
  auto* gp = static_cast<LinuxGamepadState*>(user_data);
  if (!gp || !gp->channel || !gp->window) return G_SOURCE_REMOVE;

  const bool active = gtk_window_is_active(gp->window) != FALSE;
  if (gp->was_active && !active) {
    fl_method_channel_invoke_method(gp->channel, "reset", nullptr, nullptr, nullptr, nullptr);
  }
  gp->was_active = active;

  if (++gp->scan_ticks >= 120) {
    gp->scan_ticks = 0;
    for (int i = 0; i < 4; ++i) {
      if (gp->fds[i] >= 0) continue;
      char path[32];
      snprintf(path, sizeof(path), "/dev/input/js%d", i);
      const int fd = open(path, O_RDONLY | O_NONBLOCK);
      if (fd >= 0) {
        gp->fds[i] = fd;
        gp->names[i][0] = '\0';
        if (ioctl(fd, JSIOCGNAME(sizeof(gp->names[i])), gp->names[i]) < 0) {
          snprintf(gp->names[i], sizeof(gp->names[i]), "Game Controller");
        }
        gp->stick_x[i] = 0;
        gp->stick_y[i] = 0;
        gp->hat_x[i] = 0;
        gp->hat_y[i] = 0;
        gp->lt_down[i] = false;
        gp->rt_down[i] = false;
        send_gamepad_connection(gp->channel, true, gp->names[i]);
      }
    }
  }

  for (int i = 0; i < 4; ++i) {
    if (gp->fds[i] < 0) continue;
    struct js_event ev;
    while (true) {
      const ssize_t n = read(gp->fds[i], &ev, sizeof(ev));
      if (n == static_cast<ssize_t>(sizeof(ev))) {
        const bool is_init = (ev.type & JS_EVENT_INIT) != 0;
        const uint8_t type = ev.type & ~JS_EVENT_INIT;
        if (is_init || !active) continue;
        if (type == JS_EVENT_BUTTON) {
          const char* btn = nullptr;
          switch (ev.number) {
            case 0: btn = "a"; break;
            case 1: btn = "b"; break;
            case 2: btn = "x"; break;
            case 3: btn = "y"; break;
            case 4: btn = "lb"; break;
            case 5: btn = "rb"; break;
            case 6: btn = "select"; break;
            case 7: btn = "start"; break;
            default: break;
          }
          if (btn) send_gamepad_button(gp->channel, btn, ev.value != 0);
        } else if (type == JS_EVENT_AXIS) {
          if (ev.number == 0) {
            gp->stick_x[i] = static_cast<double>(ev.value) / 32767.0;
            send_gamepad_stick(gp->channel, gp->stick_x[i], gp->stick_y[i]);
          } else if (ev.number == 1) {
            gp->stick_y[i] = -static_cast<double>(ev.value) / 32767.0;
            send_gamepad_stick(gp->channel, gp->stick_x[i], gp->stick_y[i]);
          } else if (ev.number == 6) {
            const int hx = ev.value > 16384 ? 1 : (ev.value < -16384 ? -1 : 0);
            if (hx != gp->hat_x[i]) {
              if (gp->hat_x[i] == -1) send_gamepad_button(gp->channel, "left", false);
              if (gp->hat_x[i] == 1) send_gamepad_button(gp->channel, "right", false);
              gp->hat_x[i] = hx;
              if (hx == -1) send_gamepad_button(gp->channel, "left", true);
              if (hx == 1) send_gamepad_button(gp->channel, "right", true);
            }
          } else if (ev.number == 7) {
            const int hy = ev.value > 16384 ? 1 : (ev.value < -16384 ? -1 : 0);
            if (hy != gp->hat_y[i]) {
              if (gp->hat_y[i] == -1) send_gamepad_button(gp->channel, "up", false);
              if (gp->hat_y[i] == 1) send_gamepad_button(gp->channel, "down", false);
              gp->hat_y[i] = hy;
              if (hy == -1) send_gamepad_button(gp->channel, "up", true);
              if (hy == 1) send_gamepad_button(gp->channel, "down", true);
            }
          } else if (ev.number == 2) {
            if (!gp->lt_down[i] && ev.value > 16384) {
              gp->lt_down[i] = true;
              send_gamepad_button(gp->channel, "lt", true);
            } else if (gp->lt_down[i] && ev.value < 8192) {
              gp->lt_down[i] = false;
              send_gamepad_button(gp->channel, "lt", false);
            }
          } else if (ev.number == 5) {
            if (!gp->rt_down[i] && ev.value > 16384) {
              gp->rt_down[i] = true;
              send_gamepad_button(gp->channel, "rt", true);
            } else if (gp->rt_down[i] && ev.value < 8192) {
              gp->rt_down[i] = false;
              send_gamepad_button(gp->channel, "rt", false);
            }
          }
        }
      } else {
        if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
          close(gp->fds[i]);
          gp->fds[i] = -1;
          send_gamepad_connection(gp->channel, false, gp->names[i]);
        }
        break;
      }
    }
  }
  return G_SOURCE_CONTINUE;
}

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  LinuxGamepadState* gamepad;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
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
    gtk_header_bar_set_title(header_bar, "VyseTV");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "VyseTV");
  }

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  if (!enable_video_plane_transparency(window, view)) {
    GdkRGBA background_color;
    gdk_rgba_parse(&background_color, "#000000");
    fl_view_set_background_color(view, &background_color);
  }
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // The mpv player: video (Wayland plane, or a texture on X11) and two
  // audio-only cores (music, audiobooks).
  mpv_plugin_register_with_registrar(fl_plugin_registry_get_registrar_for_plugin(FL_PLUGIN_REGISTRY(view), "MpvPlugin"));
  mpv_audio_plugin_register_with_registrar(
      fl_plugin_registry_get_registrar_for_plugin(FL_PLUGIN_REGISTRY(view), "MpvAudioPlugin"));
  mpv_audio2_plugin_register_with_registrar(
      fl_plugin_registry_get_registrar_for_plugin(FL_PLUGIN_REGISTRY(view), "MpvAudio2Plugin"));
  mpv_audio_listener_plugin_register_with_registrar(
      fl_plugin_registry_get_registrar_for_plugin(FL_PLUGIN_REGISTRY(view), "MpvAudioListenerPlugin"));

  if (!self->gamepad) {
    self->gamepad = new LinuxGamepadState();
    self->gamepad->window = window;
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    FlEngine* engine = fl_view_get_engine(view);
    self->gamepad->channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(engine), "vyse/gamepad", FL_METHOD_CODEC(codec));
    self->gamepad->timer_id = g_timeout_add(16, poll_linux_gamepads, self->gamepad);
  }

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

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->gamepad) {
    if (self->gamepad->timer_id != 0) {
      g_source_remove(self->gamepad->timer_id);
      self->gamepad->timer_id = 0;
    }
    for (int i = 0; i < 4; ++i) {
      if (self->gamepad->fds[i] >= 0) {
        close(self->gamepad->fds[i]);
        self->gamepad->fds[i] = -1;
      }
    }
    g_clear_object(&self->gamepad->channel);
    delete self->gamepad;
    self->gamepad = nullptr;
  }
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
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
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
