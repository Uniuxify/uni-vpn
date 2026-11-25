#ifndef UNI_VPN_PROCESS_LIFETIME_H_
#define UNI_VPN_PROCESS_LIFETIME_H_

#include <windows.h>

// The non-inheritable handle intentionally remains open for this process's
// lifetime. Windows closes it on normal exit or termination, killing descendants.
// Never close it early: the current process is itself a member of the job.
inline bool BindChildProcessLifetime() {
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (!job) return false;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                               &limits, sizeof(limits)) ||
      !AssignProcessToJobObject(job, GetCurrentProcess())) {
    const DWORD error = GetLastError();
    CloseHandle(job);
    SetLastError(error);
    return false;
  }
  return true;
}

#endif
