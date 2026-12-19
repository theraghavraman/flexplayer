#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <algorithm>
#include <cstring>
#include <set>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

// FlexPlayer's Linux side of the "flexplayer/native" channel (lib/native_bridge.dart):
// file and folder pickers, files given on the command line ("Open with") and
// files dropped on the window. Methods the Linux build does not have (Keychain,
// media session, keep on top, Trash) answer "not implemented", and the Dart side
// falls back as it does in tests.

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* channel;
  GtkWindow* window;
  // Media named on the command line or dropped before Dart asked for it.
  std::vector<std::string>* pending;
  gboolean dart_ready;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static const char* const kMediaExtensions[] = {
    "mkv", "mp4", "m4v", "avi", "mov", "qt", "wmv", "asf", "flv", "f4v", "webm", "mpg", "mpeg",
    "mpe", "m2v", "ts", "m2ts", "mts", "vob", "ogv", "ogm", "3gp", "3g2", "rm", "rmvb", "divx",
    "mxf", "dv", "y4m", "hevc", "h264", "h265", "av1", "ivf", "amv",
    "mp3", "flac", "wav", "aac", "m4a", "m4b", "ogg", "oga", "opus", "wma", "ac3", "eac3", "dts",
    "mka", "ape", "wv", "aiff", "aif", "mpc", "tta",
};

static const char* const kSubtitleExtensions[] = {
    "srt", "ass", "ssa", "vtt", "sub", "idx", "sup", "smi", "sami", "txt", "mks", "lrc",
};

static std::string lower_extension(const std::string& path) {
  g_autofree gchar* base = g_path_get_basename(path.c_str());
  const char* dot = strrchr(base, '.');
  if (dot == nullptr || dot == base) return "";
  g_autofree gchar* ext = g_ascii_strdown(dot + 1, -1);
  return ext;
}

static bool is_media_extension(const std::string& ext) {
  for (const char* known : kMediaExtensions) {
    if (ext == known) return true;
  }
  return false;
}

// .ts/.mts/.m2ts are also TypeScript source extensions: inside a folder, keep
// them only when the file starts with MPEG transport-stream packets (0x47
// every 188 bytes, or every 192 bytes after a 4-byte timestamp).
static bool is_media_file(const std::string& path) {
  const std::string ext = lower_extension(path);
  if (ext != "ts" && ext != "mts" && ext != "m2ts") return true;
  FILE* file = fopen(path.c_str(), "rb");
  if (file == nullptr) return false;
  unsigned char head[400];
  const size_t count = fread(head, 1, sizeof(head), file);
  fclose(file);
  auto sync = [&](size_t start, size_t stride) {
    int checked = 0;
    for (size_t i = start; i < count; i += stride) {
      if (head[i] != 0x47) return false;
      checked++;
    }
    return checked >= 2;
  };
  return sync(0, 188) || sync(4, 192);
}

// Folders become their media files, sorted the way file managers sort names
// ("ep2" before "ep10"); the same file chosen twice plays once.
static std::vector<std::string> expand_paths(const std::vector<std::string>& paths) {
  std::vector<std::string> out;
  std::set<std::string> seen;
  auto add = [&](const std::string& path) {
    g_autofree gchar* canonical = g_canonicalize_filename(path.c_str(), nullptr);
    if (seen.insert(canonical).second) out.push_back(path);
  };
  for (const std::string& path : paths) {
    if (g_file_test(path.c_str(), G_FILE_TEST_IS_DIR)) {
      GDir* dir = g_dir_open(path.c_str(), 0, nullptr);
      if (dir == nullptr) continue;
      std::vector<std::pair<std::string, std::string>> children;  // sort key, path
      const gchar* name;
      while ((name = g_dir_read_name(dir)) != nullptr) {
        if (!is_media_extension(lower_extension(name))) continue;
        g_autofree gchar* child = g_build_filename(path.c_str(), name, nullptr);
        if (!g_file_test(child, G_FILE_TEST_IS_REGULAR) || !is_media_file(child)) continue;
        g_autofree gchar* key = g_utf8_collate_key_for_filename(name, -1);
        children.emplace_back(key, child);
      }
      g_dir_close(dir);
      std::sort(children.begin(), children.end());
      for (const auto& child : children) add(child.second);
    } else if (g_file_test(path.c_str(), G_FILE_TEST_EXISTS)) {
      add(path);
    }
  }
  return out;
}

static FlValue* item_value(const std::string& path) {
  g_autofree gchar* name = g_path_get_basename(path.c_str());
  FlValue* item = fl_value_new_map();
  fl_value_set_string_take(item, "url", fl_value_new_string(path.c_str()));
  fl_value_set_string_take(item, "name", fl_value_new_string(name));
  return item;
}

static FlValue* items_value(const std::vector<std::string>& paths) {
  FlValue* list = fl_value_new_list();
  for (const std::string& path : paths) fl_value_append_take(list, item_value(path));
  return list;
}

// A command-line argument or dropped URI as a local path, or the address
// itself for streams (http, https, rtsp, ...).
static std::string argument_to_path(const char* argument) {
  g_autofree gchar* scheme = g_uri_parse_scheme(argument);
  if (scheme != nullptr && g_ascii_strcasecmp(scheme, "file") == 0) {
    g_autofree gchar* path = g_filename_from_uri(argument, nullptr, nullptr);
    return path != nullptr ? path : "";
  }
  if (scheme != nullptr) return argument;
  g_autoptr(GFile) file = g_file_new_for_commandline_arg(argument);
  g_autofree gchar* path = g_file_get_path(file);
  return path != nullptr ? path : "";
}

static void open_paths(MyApplication* self, const std::vector<std::string>& raw) {
  std::vector<std::string> local;
  std::vector<std::string> streams;
  for (const std::string& path : raw) {
    if (path.empty()) continue;
    (path.find("://") != std::string::npos ? streams : local).push_back(path);
  }
  std::vector<std::string> items = expand_paths(local);
  items.insert(items.end(), streams.begin(), streams.end());
  if (items.empty()) return;
  if (self->dart_ready && self->channel != nullptr) {
    g_autoptr(FlValue) args = items_value(items);
    fl_method_channel_invoke_method(self->channel, "openMedia", args, nullptr, nullptr, nullptr);
  } else {
    self->pending->insert(self->pending->end(), items.begin(), items.end());
  }
}

static void add_filter(GtkFileChooser* chooser, const char* title, const char* const* extensions,
                       size_t count) {
  GtkFileFilter* filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, title);
  for (size_t i = 0; i < count; i++) {
    // Match "MOVIE.MKV" as well as "movie.mkv".
    GString* glob = g_string_new("*.");
    for (const char* c = extensions[i]; *c != '\0'; c++) {
      g_string_append_printf(glob, "[%c%c]", g_ascii_tolower(*c), g_ascii_toupper(*c));
    }
    gtk_file_filter_add_pattern(filter, glob->str);
    g_string_free(glob, TRUE);
  }
  gtk_file_chooser_add_filter(chooser, filter);
  GtkFileFilter* all = gtk_file_filter_new();
  gtk_file_filter_set_name(all, "All files");
  gtk_file_filter_add_pattern(all, "*");
  gtk_file_chooser_add_filter(chooser, all);
}

enum class PickKind { kMedia, kSubtitle, kFolder };

struct PickRequest {
  PickKind kind;
  FlMethodCall* call;
};

static void on_pick_response(GtkNativeDialog* dialog, gint response, gpointer user_data) {
  PickRequest* request = static_cast<PickRequest*>(user_data);
  std::vector<std::string> paths;
  if (response == GTK_RESPONSE_ACCEPT) {
    GSList* files = gtk_file_chooser_get_files(GTK_FILE_CHOOSER(dialog));
    for (GSList* l = files; l != nullptr; l = l->next) {
      g_autofree gchar* path = g_file_get_path(G_FILE(l->data));
      if (path != nullptr) paths.push_back(path);
    }
    g_slist_free_full(files, g_object_unref);
  }
  g_autoptr(FlValue) value = nullptr;
  switch (request->kind) {
    case PickKind::kMedia:
      value = items_value(expand_paths(paths));
      break;
    case PickKind::kSubtitle:
      value = paths.empty() ? fl_value_new_null() : item_value(paths.front());
      break;
    case PickKind::kFolder:
      value = paths.empty() ? fl_value_new_null() : fl_value_new_string(paths.front().c_str());
      break;
  }
  fl_method_call_respond_success(request->call, value, nullptr);
  g_object_unref(request->call);
  delete request;
  g_object_unref(dialog);
}

static void pick(MyApplication* self, FlMethodCall* call, PickKind kind) {
  const bool folder = kind == PickKind::kFolder;
  const char* title = kind == PickKind::kMedia      ? "Open Media"
                      : kind == PickKind::kSubtitle ? "Load Subtitle"
                                                    : "Add Folder";
  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      title, self->window,
      folder ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER : GTK_FILE_CHOOSER_ACTION_OPEN,
      folder ? "Add Folder" : "Open", "Cancel");
  GtkFileChooser* chooser = GTK_FILE_CHOOSER(dialog);
  gtk_file_chooser_set_select_multiple(chooser, kind == PickKind::kMedia);
  gtk_file_chooser_set_local_only(chooser, TRUE);
  if (kind == PickKind::kMedia) {
    add_filter(chooser, "Video and audio", kMediaExtensions, G_N_ELEMENTS(kMediaExtensions));
  } else if (kind == PickKind::kSubtitle) {
    add_filter(chooser, "Subtitles", kSubtitleExtensions, G_N_ELEMENTS(kSubtitleExtensions));
  }
  PickRequest* request = new PickRequest{kind, FL_METHOD_CALL(g_object_ref(call))};
  g_signal_connect(dialog, "response", G_CALLBACK(on_pick_response), request);
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(dialog));
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(call);
  if (strcmp(method, "getInitialMedia") == 0) {
    self->dart_ready = TRUE;
    g_autoptr(FlValue) items = items_value(*self->pending);
    self->pending->clear();
    fl_method_call_respond_success(call, items, nullptr);
  } else if (strcmp(method, "pickMedia") == 0) {
    pick(self, call, PickKind::kMedia);
  } else if (strcmp(method, "pickSubtitle") == 0) {
    pick(self, call, PickKind::kSubtitle);
  } else if (strcmp(method, "pickFolder") == 0) {
    pick(self, call, PickKind::kFolder);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

// Files and folders dragged onto the window open like a Finder drop on the Mac.
static void on_drag_data_received(GtkWidget* widget, GdkDragContext* context, gint x, gint y,
                                  GtkSelectionData* data, guint info, guint time,
                                  gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  gchar** uris = gtk_selection_data_get_uris(data);
  std::vector<std::string> paths;
  for (gchar** uri = uris; uri != nullptr && *uri != nullptr; uri++) {
    paths.push_back(argument_to_path(*uri));
  }
  g_strfreev(uris);
  gtk_drag_finish(context, !paths.empty(), FALSE, time);
  open_paths(self, paths);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window = GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  gtk_window_set_default_size(window, 1280, 720);
  GdkGeometry hints;
  hints.min_width = 480;
  hints.min_height = 320;
  gtk_window_set_geometry_hints(window, nullptr, &hints, GDK_HINT_MIN_SIZE);
  gtk_window_set_title(window, "FlexPlayer");
  gtk_window_set_icon_name(window, APPLICATION_ID);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb), self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                                        "flexplayer/native", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb, self, nullptr);

  static const GtkTargetEntry targets[] = {{const_cast<gchar*>("text/uri-list"), 0, 0}};
  gtk_drag_dest_set(GTK_WIDGET(window), GTK_DEST_DEFAULT_ALL, targets, G_N_ELEMENTS(targets),
                    GDK_ACTION_COPY);
  g_signal_connect(window, "drag-data-received", G_CALLBACK(on_drag_data_received), self);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line. Arguments are media to open
// (files, folders, file:// URIs or stream addresses); Dart receives none.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  std::vector<std::string> paths;
  for (gchar** arg = *arguments + 1; *arg != nullptr; arg++) {
    if ((*arg)[0] == '-') continue;  // GTK/Flutter options, not media
    paths.push_back(argument_to_path(*arg));
  }
  self->dart_entrypoint_arguments = g_new0(gchar*, 1);
  open_paths(self, paths);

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
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_finalize(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  delete self->pending;
  G_OBJECT_CLASS(my_application_parent_class)->finalize(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
  G_OBJECT_CLASS(klass)->finalize = my_application_finalize;
}

static void my_application_init(MyApplication* self) {
  self->pending = new std::vector<std::string>();
  self->dart_ready = FALSE;
}

MyApplication* my_application_new() {
  // The program name matches the application ID and the .desktop file, so
  // desktops show FlexPlayer's name and icon for the window.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(), "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_NON_UNIQUE, nullptr));
}
