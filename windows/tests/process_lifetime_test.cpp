#include <windows.h>
#include <cstdio>
#include <cstdlib>
#include <string>

#include "../runner/process_lifetime.h"

PROCESS_INFORMATION Spawn(const std::wstring& arguments, HANDLE output = nullptr) {
  wchar_t executable[MAX_PATH];
  GetModuleFileNameW(nullptr, executable, MAX_PATH);
  std::wstring command = L"\"" + std::wstring(executable) + L"\" " + arguments;
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  if (output) {
    startup.dwFlags = STARTF_USESTDHANDLES;
    startup.hStdOutput = output;
    startup.hStdError = output;
    startup.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
  }
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(nullptr, command.data(), nullptr, nullptr, output != nullptr,
                      CREATE_NO_WINDOW, nullptr, nullptr, &startup, &process)) {
    std::fprintf(stderr, "CreateProcess failed: %lu\n", GetLastError());
  }
  if (process.hThread) CloseHandle(process.hThread);
  return process;
}

int wmain(int argc, wchar_t** argv) {
  if (argc != 2) return 2;
  const std::wstring mode = argv[1];
  if (mode == L"child") { Sleep(60000); return 0; }
  if (mode == L"parent-normal" || mode == L"parent-terminated") {
    if (!BindChildProcessLifetime()) return 3;
    const auto child = Spawn(L"child");
    if (!child.hProcess) return 4;
    std::printf("%lu\n", child.dwProcessId);
    std::fflush(stdout);
    CloseHandle(child.hProcess);
    Sleep(mode == L"parent-normal" ? 2000 : 60000);
    return 0;
  }
  // A control process outside the job must survive the other parent's exit.
  auto control = Spawn(L"child");
  if (!control.hProcess) return 5;
  SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  HANDLE read = nullptr, write = nullptr;
  if (!CreatePipe(&read, &write, &security, 0)) return 6;
  SetHandleInformation(read, HANDLE_FLAG_INHERIT, 0);
  auto parent = Spawn(mode == L"normal" ? L"parent-normal" : L"parent-terminated", write);
  CloseHandle(write);
  std::string line;
  char value;
  DWORD count;
  while (ReadFile(read, &value, 1, &count, nullptr) && count && value != '\n') line += value;
  CloseHandle(read);
  const DWORD child_id = std::strtoul(line.c_str(), nullptr, 10);
  HANDLE child = OpenProcess(SYNCHRONIZE | PROCESS_TERMINATE, FALSE, child_id);
  const bool started = parent.hProcess && child && WaitForSingleObject(child, 0) == WAIT_TIMEOUT;
  if (mode == L"terminated" && parent.hProcess) TerminateProcess(parent.hProcess, 42);
  const bool parent_exited = parent.hProcess && WaitForSingleObject(parent.hProcess, 5000) == WAIT_OBJECT_0;
  const bool child_exited = child && WaitForSingleObject(child, 5000) == WAIT_OBJECT_0;
  const bool control_alive = WaitForSingleObject(control.hProcess, 0) == WAIT_TIMEOUT;
  if (child) { TerminateProcess(child, 0); CloseHandle(child); }
  if (parent.hProcess) { TerminateProcess(parent.hProcess, 0); CloseHandle(parent.hProcess); }
  TerminateProcess(control.hProcess, 0);
  WaitForSingleObject(control.hProcess, 5000);
  CloseHandle(control.hProcess);
  if (!started || !parent_exited || !child_exited || !control_alive) {
    std::fprintf(stderr, "started=%d parent_exited=%d child_exited=%d control_alive=%d\n", started, parent_exited, child_exited, control_alive);
    return 1;
  }
  return 0;
}
