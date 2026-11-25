# ADR 0008: One application instance per Windows user data directory

Date: 2026-11-25

The runner opens `.instance.lock` in the same Roaming AppData product directory used by the Dart repository. It requests no file sharing and keeps a non-inheritable handle for the process lifetime. Acquire it before initializing Flutter or reading application state. A sharing violation produces an already-running message and exits; other access errors produce a startup error. No existing process is terminated or remotely controlled.

Use a file in the user profile rather than a fixed session mutex: it follows the user's state across login sessions and avoids confusing stale PID files with live ownership. Windows releases the handle after normal or forced process exit. The empty file may remain and must not be deleted to force another instance to run.

The native integration test holds the file in another process, checks rejection of a contender, terminates the holder, and confirms that a new contender succeeds. Allowing read/write sharing made the concurrent-process assertion fail. Restore and rerun passed. Elevation changes for the same user, redirected roaming profiles, and running two actual packaged clients still need manual checks. The test does not establish a global machine-wide lock across different users with separate state directories; cross-user tunnel coordination remains a release consideration.

Reference: [Microsoft guidance on per-user single-instance locking](https://learn.microsoft.com/en-us/windows/win32/api/synchapi/nf-synchapi-createmutexw).
