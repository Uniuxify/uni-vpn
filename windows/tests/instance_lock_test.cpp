#include <windows.h>
#include <cstdio>
#include <string>
#include "../runner/instance_lock.h"

PROCESS_INFORMATION Start(const std::wstring& arguments) {
  wchar_t executable[MAX_PATH];
  GetModuleFileNameW(nullptr, executable, MAX_PATH);
  auto command = L"\"" + std::wstring(executable) + L"\" " + arguments;
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process{};
  CreateProcessW(nullptr, command.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW,
                 nullptr, nullptr, &startup, &process);
  if (process.hThread) CloseHandle(process.hThread);
  return process;
}

DWORD Probe(const std::wstring& path) {
  auto child = Start(L"probe \"" + path + L"\"");
  if (!child.hProcess) return 99;
  DWORD code = 99;
  if (WaitForSingleObject(child.hProcess, 5000) == WAIT_OBJECT_0) GetExitCodeProcess(child.hProcess, &code);
  else TerminateProcess(child.hProcess, 99);
  CloseHandle(child.hProcess);
  return code;
}

int wmain(int argc, wchar_t** argv) {
  if (argc >= 3) {
    const HANDLE lock = LockInstanceFile(argv[2]);
    if (lock == INVALID_HANDLE_VALUE) return GetLastError() == ERROR_SHARING_VIOLATION ? 10 : 20;
    if (std::wstring(argv[1]) == L"holder" && argc == 4) {
      HANDLE ready = OpenEventW(EVENT_MODIFY_STATE, FALSE, argv[3]);
      if (!ready) return 21;
      SetEvent(ready);
      CloseHandle(ready);
      Sleep(60000);
    }
    CloseHandle(lock);
    return 0;
  }
  wchar_t temporary[MAX_PATH], path[MAX_PATH];
  GetTempPathW(MAX_PATH, temporary);
  if (!GetTempFileNameW(temporary, L"uvp", 0, path)) return 30;
  const auto event_name = L"Local\\UniVpnLockTest-" + std::to_wstring(GetCurrentProcessId());
  HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, event_name.c_str());
  auto holder = Start(L"holder \"" + std::wstring(path) + L"\" \"" + event_name + L"\"");
  const bool started = holder.hProcess && WaitForSingleObject(ready, 5000) == WAIT_OBJECT_0;
  const DWORD concurrent = started ? Probe(path) : 99;
  if (holder.hProcess) {
    TerminateProcess(holder.hProcess, 42);
    WaitForSingleObject(holder.hProcess, 5000);
    CloseHandle(holder.hProcess);
  }
  const DWORD restarted = Probe(path);
  CloseHandle(ready);
  DeleteFileW(path);
  if (!started || concurrent != 10 || restarted != 0) {
    std::fprintf(stderr, "started=%d concurrent=%lu restarted=%lu\n", started, concurrent, restarted);
    return 1;
  }
  return 0;
}
