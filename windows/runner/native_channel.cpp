#include "native_channel.h"

#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shellapi.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <filesystem>
#include <string>

namespace {

constexpr char kChannelName[] = "app.inf.flutter/native";

std::string g_pending_link;

std::string ToLowerAscii(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return value;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                       static_cast<int>(utf8.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      wide.data(), size);
  return wide;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                       static_cast<int>(wide.size()), nullptr,
                                       0, nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string utf8(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      utf8.data(), size, nullptr, nullptr);
  return utf8;
}

int HexDigitValue(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

std::string PercentDecode(const std::string& input) {
  std::string output;
  output.reserve(input.size());
  for (size_t i = 0; i < input.size(); ++i) {
    if (input[i] == '%' && i + 2 < input.size()) {
      const int hi = HexDigitValue(input[i + 1]);
      const int lo = HexDigitValue(input[i + 2]);
      if (hi >= 0 && lo >= 0) {
        output.push_back(static_cast<char>((hi << 4) | lo));
        i += 2;
        continue;
      }
    }
    output.push_back(input[i] == '+' ? ' ' : input[i]);
  }
  return output;
}

std::string ExtractLink(const std::string& raw) {
  if (raw.empty()) return std::string();
  const size_t colon = raw.find(':');
  if (colon == std::string::npos) return std::string();
  const std::string scheme = ToLowerAscii(raw.substr(0, colon));
  if (scheme == "http" || scheme == "https" || scheme == "sinaweibo") {
    return raw;
  }
  if (scheme == "inf") {
    const std::string lower = ToLowerAscii(raw);
    if (lower.rfind("inf://open?", 0) == 0) {
      const std::string query = raw.substr(std::string("inf://open?").size());
      size_t start = 0;
      while (start < query.size()) {
        const size_t amp = query.find('&', start);
        const std::string pair = query.substr(
            start, amp == std::string::npos ? std::string::npos : amp - start);
        if (pair.rfind("url=", 0) == 0) {
          return PercentDecode(pair.substr(4));
        }
        if (amp == std::string::npos) break;
        start = amp + 1;
      }
    }
  }
  return std::string();
}

const flutter::EncodableMap* GetArgsMap(
    const flutter::MethodCall<flutter::EncodableValue>& call) {
  return std::get_if<flutter::EncodableMap>(call.arguments());
}

std::string GetStringArg(const flutter::EncodableMap* map, const char* key) {
  if (!map) return std::string();
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return std::string();
  if (const auto* value = std::get_if<std::string>(&it->second)) {
    return *value;
  }
  return std::string();
}

std::wstring SanitizeFileName(const std::wstring& raw) {
  std::wstring safe;
  safe.reserve(raw.size());
  for (wchar_t ch : raw) {
    if (ch < 0x20 || ch == L'<' || ch == L'>' || ch == L':' || ch == L'"' ||
        ch == L'/' || ch == L'\\' || ch == L'|' || ch == L'?' || ch == L'*') {
      safe.push_back(L'_');
    } else {
      safe.push_back(ch);
    }
  }
  while (!safe.empty() && (safe.back() == L'.' || safe.back() == L' ')) {
    safe.pop_back();
  }
  return safe;
}

bool OpenUrlWithShell(const std::string& raw_url) {
  if (raw_url.empty()) return false;
  const std::wstring wide_url = Utf8ToWide(raw_url);
  if (wide_url.empty()) return false;
  const HINSTANCE result = ShellExecuteW(
      nullptr, L"open", wide_url.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(result) > 32;
}

std::filesystem::path ResolvePicturesDir() {
  PWSTR known_path = nullptr;
  std::filesystem::path dir;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Pictures, 0, nullptr, &known_path)) &&
      known_path != nullptr) {
    dir = std::filesystem::path(known_path) / L"INF";
    CoTaskMemFree(known_path);
    return dir;
  }
  if (known_path != nullptr) {
    CoTaskMemFree(known_path);
  }
  wchar_t profile[MAX_PATH] = {};
  const DWORD len = GetEnvironmentVariableW(L"USERPROFILE", profile, MAX_PATH);
  if (len > 0 && len < MAX_PATH) {
    return std::filesystem::path(profile) / L"Pictures" / L"INF";
  }
  return std::filesystem::path();
}

std::string SaveFileToPictures(const std::string& source_utf8,
                               const std::string& suggested_utf8) {
  if (source_utf8.empty()) return std::string();
  const std::filesystem::path source(Utf8ToWide(source_utf8));
  std::error_code ec;
  if (!std::filesystem::exists(source, ec) || ec) {
    return std::string();
  }
  const std::filesystem::path target_dir = ResolvePicturesDir();
  if (target_dir.empty()) return std::string();
  std::filesystem::create_directories(target_dir, ec);
  if (ec) return std::string();

  std::wstring name = SanitizeFileName(Utf8ToWide(suggested_utf8));
  if (name.empty()) {
    name = SanitizeFileName(source.filename().wstring());
  }
  if (name.empty()) {
    name = L"INF-media";
  }

  std::filesystem::path target = target_dir / name;
  if (std::filesystem::exists(target, ec)) {
    const std::wstring stem = target.stem().wstring();
    const std::wstring ext = target.extension().wstring();
    for (int index = 1; index < 1000; ++index) {
      const std::filesystem::path candidate =
          target_dir / (stem + L" (" + std::to_wstring(index) + L")" + ext);
      if (!std::filesystem::exists(candidate, ec)) {
        target = candidate;
        break;
      }
    }
  }

  std::filesystem::copy_file(
      source, target, std::filesystem::copy_options::overwrite_existing, ec);
  if (ec) return std::string();
  return WideToUtf8(target.wstring());
}

}  // namespace

NativeChannel::NativeChannel(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleMethodCall(call, std::move(result));
      });
}

NativeChannel::~NativeChannel() {
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
  }
}

void NativeChannel::CaptureArgs(const std::vector<std::string>& args) {
  for (const auto& arg : args) {
    const std::string link = ExtractLink(arg);
    if (!link.empty()) {
      g_pending_link = link;
      break;
    }
  }
}

void NativeChannel::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = GetArgsMap(call);

  if (method == "takeLink") {
    if (g_pending_link.empty()) {
      result->Success(flutter::EncodableValue());
    } else {
      const std::string link = g_pending_link;
      g_pending_link.clear();
      result->Success(flutter::EncodableValue(link));
    }
    return;
  }

  if (method == "openUrl") {
    const std::string url = GetStringArg(args, "url");
    result->Success(flutter::EncodableValue(OpenUrlWithShell(url)));
    return;
  }

  if (method == "saveImage" || method == "saveVideo") {
    const std::string path = GetStringArg(args, "path");
    const std::string name = GetStringArg(args, "name");
    const std::string saved = SaveFileToPictures(path, name);
    if (saved.empty()) {
      result->Success(flutter::EncodableValue());
    } else {
      result->Success(flutter::EncodableValue(saved));
    }
    return;
  }

  if (method == "saveMotionPhoto") {
    const std::string image = GetStringArg(args, "image");
    const std::string name = GetStringArg(args, "name");
    const std::string saved = SaveFileToPictures(image, name);
    if (saved.empty()) {
      result->Success(flutter::EncodableValue());
    } else {
      result->Success(flutter::EncodableValue(saved));
    }
    return;
  }

  // Cookies are bridged through webview_all_windows in Dart; keep safe no-op
  // responses here so direct channel invocations stay well-defined.
  if (method == "getCookies") {
    result->Success(flutter::EncodableValue(std::string()));
    return;
  }

  if (method == "setCookie" || method == "clearCookies" ||
      method == "clearAuthCookies" || method == "haptic" ||
      method == "setBrightness" || method == "keepScreenOn" ||
      method == "share") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "isMetered" || method == "openDefaultLinkSettings" ||
      method == "isPipAvailable" || method == "enterPip" ||
      method == "isHdrSupported" || method == "setHdrMode" ||
      method == "hasHdrGainmap" || method == "setAudioFocus" ||
      method == "setVolume") {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  if (method == "installApk") {
    result->Success(flutter::EncodableValue(std::string("unsupported")));
    return;
  }

  if (method == "userAgent" || method == "sdkInt" || method == "brightness" ||
      method == "volume" || method == "currentLocation" ||
      method == "peakRefreshRate" || method == "weiboSign" ||
      method == "weiboI" || method == "weiboCum" ||
      method == "clientDeviceInfo") {
    result->Success(flutter::EncodableValue());
    return;
  }

  result->NotImplemented();
}
