#include "flutter_window.h"

#include <windows.h>

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <wincred.h>

#include <algorithm>
#include <cwctype>
#include <optional>
#include <set>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

#pragma comment(lib, "shlwapi.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "advapi32.lib")

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

// Same list as NativeBridge.mediaExtensions in MainFlutterWindow.swift.
const std::set<std::wstring>& MediaExtensions() {
  static const std::set<std::wstring> extensions = {
      L"mkv",  L"mp4",  L"m4v",  L"avi",  L"mov",  L"qt",   L"wmv",  L"asf",
      L"flv",  L"f4v",  L"webm", L"mpg",  L"mpeg", L"mpe",  L"m2v",  L"ts",
      L"m2ts", L"mts",  L"vob",  L"ogv",  L"ogm",  L"3gp",  L"3g2",  L"rm",
      L"rmvb", L"divx", L"mxf",  L"dv",   L"y4m",  L"hevc", L"h264", L"h265",
      L"av1",  L"ivf",  L"amv",  L"mp3",  L"flac", L"wav",  L"aac",  L"m4a",
      L"m4b",  L"ogg",  L"oga",  L"opus", L"wma",  L"ac3",  L"eac3", L"dts",
      L"mka",  L"ape",  L"wv",   L"aiff", L"aif",  L"mpc",  L"tta",
  };
  return extensions;
}

std::string Utf8(const std::wstring& text) {
  if (text.empty()) return std::string();
  const int length = static_cast<int>(text.size());
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, text.c_str(), length,
                                         nullptr, 0, nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string out(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text.c_str(), length, out.data(), size,
                        nullptr, nullptr);
  return out;
}

std::wstring Wide(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int length = static_cast<int>(text.size());
  const int size =
      ::MultiByteToWideChar(CP_UTF8, 0, text.c_str(), length, nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(size), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.c_str(), length, out.data(), size);
  return out;
}

std::wstring Lower(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(), [](wchar_t c) {
    return static_cast<wchar_t>(std::towlower(c));
  });
  return text;
}

std::wstring Extension(const std::wstring& path) {
  const wchar_t* ext = ::PathFindExtensionW(path.c_str());
  if (ext == nullptr || *ext == L'\0') return std::wstring();
  return Lower(std::wstring(ext + 1));
}

// .ts/.mts/.m2ts are also TypeScript source extensions: inside a folder,
// keep them only when the file starts with MPEG transport-stream packets.
bool IsMediaFile(const std::wstring& path) {
  const std::wstring ext = Extension(path);
  if (ext != L"ts" && ext != L"mts" && ext != L"m2ts") return true;
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_READ,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  unsigned char head[400] = {};
  DWORD read = 0;
  const BOOL ok = ::ReadFile(file, head, sizeof(head), &read, nullptr);
  ::CloseHandle(file);
  if (!ok) return false;
  auto sync = [&](DWORD start, DWORD stride) {
    int checked = 0;
    for (DWORD i = start; i < read; i += stride) {
      if (head[i] != 0x47) return false;
      ++checked;
    }
    return checked >= 2;
  };
  return sync(0, 188) || sync(4, 192);
}

// Folders become their media files, sorted like Explorer ("ep2" before
// "ep10"); the same file chosen twice plays once.
std::vector<std::wstring> Expand(const std::vector<std::wstring>& paths) {
  std::vector<std::wstring> out;
  std::set<std::wstring> seen;
  auto add = [&](const std::wstring& path) {
    wchar_t full[4096];
    const DWORD n = ::GetFullPathNameW(path.c_str(), 4096, full, nullptr);
    const std::wstring key = Lower(n > 0 && n < 4096 ? std::wstring(full) : path);
    if (seen.insert(key).second) out.push_back(path);
  };
  for (const std::wstring& path : paths) {
    // Network shares (\\server\share, //server/share) are not played, as on
    // the other platforms; don't even touch them, since accessing a share
    // can send the user's Windows credentials to that server.
    if (path.size() >= 2 && (path[0] == L'\\' || path[0] == L'/') &&
        (path[1] == L'\\' || path[1] == L'/')) {
      continue;
    }
    const DWORD attributes = ::GetFileAttributesW(path.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) continue;
    if ((attributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      add(path);
      continue;
    }
    std::vector<std::wstring> names;
    WIN32_FIND_DATAW data;
    HANDLE find = ::FindFirstFileW((path + L"\\*").c_str(), &data);
    if (find != INVALID_HANDLE_VALUE) {
      do {
        if ((data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) continue;
        std::wstring name = data.cFileName;
        if (MediaExtensions().count(Extension(name)) == 0) continue;
        names.push_back(std::move(name));
      } while (::FindNextFileW(find, &data));
      ::FindClose(find);
    }
    std::sort(names.begin(), names.end(),
              [](const std::wstring& a, const std::wstring& b) {
                return ::StrCmpLogicalW(a.c_str(), b.c_str()) < 0;
              });
    std::wstring base = path;
    if (!base.empty() && base.back() != L'\\' && base.back() != L'/') {
      base += L'\\';
    }
    for (const std::wstring& name : names) {
      const std::wstring file = base + name;
      if (IsMediaFile(file)) add(file);
    }
  }
  return out;
}

EncodableValue Item(const std::wstring& path) {
  return EncodableValue(EncodableMap{
      {EncodableValue("url"), EncodableValue(Utf8(path))},
      {EncodableValue("name"),
       EncodableValue(Utf8(::PathFindFileNameW(path.c_str())))},
  });
}

EncodableList Items(const std::vector<std::wstring>& paths) {
  EncodableList items;
  for (const std::wstring& path : paths) items.push_back(Item(path));
  return items;
}

enum class PickKind { kMedia, kSubtitle, kFolder };

std::vector<std::wstring> ShowOpenDialog(HWND owner, PickKind kind) {
  std::vector<std::wstring> out;
  IFileOpenDialog* dialog = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&dialog)))) {
    return out;
  }
  FILEOPENDIALOGOPTIONS options = 0;
  dialog->GetOptions(&options);
  options |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
  if (kind == PickKind::kFolder) {
    options |= FOS_PICKFOLDERS;
    dialog->SetTitle(L"Add Folder");
    dialog->SetOkButtonLabel(L"Add Folder");
  } else {
    options |= FOS_FILEMUSTEXIST;
  }
  if (kind == PickKind::kMedia) options |= FOS_ALLOWMULTISELECT;
  dialog->SetOptions(options);

  std::wstring media_pattern;
  for (const std::wstring& ext : MediaExtensions()) {
    if (!media_pattern.empty()) media_pattern += L";";
    media_pattern += L"*." + ext;
  }
  if (kind == PickKind::kMedia) {
    const COMDLG_FILTERSPEC filters[] = {
        {L"Video and audio files", media_pattern.c_str()},
        {L"All files", L"*.*"},
    };
    dialog->SetFileTypes(2, filters);
    dialog->SetTitle(L"Open Media");
  } else if (kind == PickKind::kSubtitle) {
    const COMDLG_FILTERSPEC filters[] = {
        {L"Subtitles", L"*.srt;*.ass;*.ssa;*.vtt;*.sub;*.idx;*.smi;*.sup;*.txt"},
        {L"All files", L"*.*"},
    };
    dialog->SetFileTypes(2, filters);
    dialog->SetTitle(L"Load Subtitle");
  }

  if (SUCCEEDED(dialog->Show(owner))) {
    IShellItemArray* results = nullptr;
    if (SUCCEEDED(dialog->GetResults(&results))) {
      DWORD count = 0;
      results->GetCount(&count);
      for (DWORD i = 0; i < count; ++i) {
        IShellItem* item = nullptr;
        if (FAILED(results->GetItemAt(i, &item))) continue;
        PWSTR path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
          out.emplace_back(path);
          ::CoTaskMemFree(path);
        }
        item->Release();
      }
      results->Release();
    }
  }
  dialog->Release();
  return out;
}

// Secrets live in Windows Credential Manager, per user, as
// "FlexPlayer/<key>" generic credentials.
std::wstring CredentialTarget(const std::string& key) {
  return L"FlexPlayer/" + Wide(key);
}

std::optional<std::string> SecureRead(const std::string& key) {
  const std::wstring target = CredentialTarget(key);
  PCREDENTIALW credential = nullptr;
  if (!::CredReadW(target.c_str(), CRED_TYPE_GENERIC, 0, &credential)) {
    return std::nullopt;
  }
  std::string value;
  if (credential->CredentialBlob != nullptr &&
      credential->CredentialBlobSize > 0) {
    value.assign(reinterpret_cast<const char*>(credential->CredentialBlob),
                 credential->CredentialBlobSize);
  }
  ::CredFree(credential);
  return value;
}

bool SecureWrite(const std::string& key, const std::string& value) {
  std::wstring target = CredentialTarget(key);
  std::wstring user = L"FlexPlayer";
  std::string blob = value;
  CREDENTIALW credential = {};
  credential.Type = CRED_TYPE_GENERIC;
  credential.TargetName = target.data();
  credential.UserName = user.data();
  credential.CredentialBlobSize = static_cast<DWORD>(blob.size());
  credential.CredentialBlob =
      blob.empty() ? nullptr : reinterpret_cast<LPBYTE>(blob.data());
  credential.Persist = CRED_PERSIST_LOCAL_MACHINE;
  return ::CredWriteW(&credential, 0) == TRUE;
}

bool SecureDelete(const std::string& key) {
  const std::wstring target = CredentialTarget(key);
  if (::CredDeleteW(target.c_str(), CRED_TYPE_GENERIC, 0)) return true;
  return ::GetLastError() == ERROR_NOT_FOUND;
}

const EncodableValue* Argument(const EncodableValue* arguments,
                               const char* name) {
  const auto* map = std::get_if<EncodableMap>(arguments);
  if (map == nullptr) return nullptr;
  auto it = map->find(EncodableValue(name));
  return it == map->end() ? nullptr : &it->second;
}

std::optional<std::string> StringArgument(const EncodableValue* arguments,
                                          const char* name) {
  const EncodableValue* value = Argument(arguments, name);
  if (value == nullptr) return std::nullopt;
  if (const auto* text = std::get_if<std::string>(value)) return *text;
  return std::nullopt;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      flutter_controller_->engine()->messenger(), "flexplayer/native",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleCall(call, std::move(result));
      });

  // Files passed on the command line ("Open with", file associations).
  std::vector<std::wstring> initial;
  for (const std::string& argument : GetCommandLineArguments()) {
    initial.push_back(Wide(argument));
  }
  OpenPaths(initial);

  // Files and folders dragged onto the window.
  ::DragAcceptFiles(GetHandle(), TRUE);

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::OpenPaths(const std::vector<std::wstring>& paths) {
  EncodableList items = Items(Expand(paths));
  if (items.empty()) return;
  if (dart_ready_ && channel_) {
    channel_->InvokeMethod("openMedia",
                           std::make_unique<EncodableValue>(std::move(items)));
  } else {
    for (EncodableValue& item : items) pending_.push_back(std::move(item));
  }
}

void FlutterWindow::HandleCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  const EncodableValue* arguments = call.arguments();

  if (method == "getInitialMedia") {
    dart_ready_ = true;
    EncodableList items = std::move(pending_);
    pending_.clear();
    result->Success(EncodableValue(std::move(items)));
  } else if (method == "pickMedia") {
    result->Success(EncodableValue(
        Items(Expand(ShowOpenDialog(GetHandle(), PickKind::kMedia)))));
  } else if (method == "pickSubtitle") {
    const std::vector<std::wstring> chosen =
        ShowOpenDialog(GetHandle(), PickKind::kSubtitle);
    if (chosen.empty()) {
      result->Success();
    } else {
      result->Success(Item(chosen.front()));
    }
  } else if (method == "pickFolder") {
    const std::vector<std::wstring> chosen =
        ShowOpenDialog(GetHandle(), PickKind::kFolder);
    if (chosen.empty()) {
      result->Success();
    } else {
      result->Success(EncodableValue(Utf8(chosen.front())));
    }
  } else if (method == "secureRead" || method == "secureWrite" ||
             method == "secureDelete") {
    const std::optional<std::string> key = StringArgument(arguments, "key");
    if (!key) {
      result->Success();
      return;
    }
    if (method == "secureRead") {
      const std::optional<std::string> value = SecureRead(*key);
      if (value) {
        result->Success(EncodableValue(*value));
      } else {
        result->Success();
      }
    } else if (method == "secureWrite") {
      const std::string value =
          StringArgument(arguments, "value").value_or(std::string());
      result->Success(EncodableValue(SecureWrite(*key, value)));
    } else {
      result->Success(EncodableValue(SecureDelete(*key)));
    }
  } else if (method == "setKeepOnTop") {
    bool on = false;
    if (const EncodableValue* value = Argument(arguments, "on")) {
      if (const auto* flag = std::get_if<bool>(value)) on = *flag;
    }
    ::SetWindowPos(GetHandle(), on ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    result->Success(EncodableValue(true));
  } else if (method == "mediaSession") {
    result->Success(EncodableValue(true));
  } else if (method == "trashFiles") {
    // Moves library files to the Recycle Bin and answers with the paths that
    // went (or were already gone).
    EncodableList trashed;
    if (const EncodableValue* value = Argument(arguments, "paths")) {
      if (const auto* list = std::get_if<EncodableList>(value)) {
        for (const EncodableValue& item : *list) {
          const auto* path = std::get_if<std::string>(&item);
          if (path == nullptr || path->empty()) continue;
          std::wstring from = Wide(*path);
          std::replace(from.begin(), from.end(), L'/', L'\\');
          from.push_back(L'\0');  // SHFileOperation wants a double-null end.
          SHFILEOPSTRUCTW op = {};
          op.hwnd = GetHandle();
          op.wFunc = FO_DELETE;
          op.pFrom = from.c_str();
          op.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT |
                      FOF_NOERRORUI;
          const int status = ::SHFileOperationW(&op);
          if ((status == 0 && !op.fAnyOperationsAborted) ||
              !::PathFileExistsW(from.c_str())) {
            trashed.push_back(EncodableValue(*path));
          }
        }
      }
    }
    result->Success(EncodableValue(trashed));
  } else {
    result->NotImplemented();
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_DROPFILES: {
      HDROP drop = reinterpret_cast<HDROP>(wparam);
      const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      std::vector<std::wstring> paths;
      for (UINT i = 0; i < count; ++i) {
        const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
        std::wstring path(static_cast<size_t>(length) + 1, L'\0');
        ::DragQueryFileW(drop, i, path.data(), length + 1);
        path.resize(length);
        paths.push_back(std::move(path));
      }
      ::DragFinish(drop);
      OpenPaths(paths);
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
