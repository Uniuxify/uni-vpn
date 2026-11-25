#ifndef UNI_VPN_INSTANCE_LOCK_H_
#define UNI_VPN_INSTANCE_LOCK_H_

#include <windows.h>
#include <shlobj.h>
#include <string>

// Non-inheritable, exclusive file handle; Windows releases it even after a crash.
// The empty lock file may remain on disk and is not evidence of a running app.
inline HANDLE LockInstanceFile(const std::wstring& path) {
  return CreateFileW(path.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                     OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
}

inline HANDLE LockApplicationInstance() {
  PWSTR roaming = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr, &roaming))) {
    SetLastError(ERROR_PATH_NOT_FOUND);
    return INVALID_HANDLE_VALUE;
  }
  std::wstring directory = std::wstring(roaming) + L"\\Uni VPN Project\\Uni VPN";
  CoTaskMemFree(roaming);
  const int result = SHCreateDirectoryExW(nullptr, directory.c_str(), nullptr);
  if (result != ERROR_SUCCESS && result != ERROR_ALREADY_EXISTS && result != ERROR_FILE_EXISTS) {
    SetLastError(static_cast<DWORD>(result));
    return INVALID_HANDLE_VALUE;
  }
  return LockInstanceFile(directory + L"\\.instance.lock");
}

#endif
