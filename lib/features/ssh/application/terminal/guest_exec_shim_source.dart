/// Lets Debian start `#!` scripts on a phone where proot cannot.
///
/// Device log: in the Debian guest every script run directly ends in
/// "bad interpreter: Bad address" (compat mode, classic and PTY alike), so apt-key,
/// dpkg maintainer scripts, pip's command-line tools and ./configure all fail,
/// while ordinary programs start fine. [guestExecShimSource] is a small C library
/// loaded with LD_PRELOAD that reads the `#!` line itself and starts the
/// interpreter with the script as its argument, as the kernel would. It is written
/// into the Debian file system by the app and compiled once by the person with gcc;
/// the app preloads it only when the compiled library exists.
const String guestExecShimSource = r'''/*
 * Python Runner: run "#!" scripts without asking the kernel (or proot) to do it.
 *
 * Inside the Debian guest proot cannot start scripts on this device
 * ("bad interpreter: Bad address"), but it starts ordinary programs. This
 * library, loaded with LD_PRELOAD, catches the exec functions of the C library,
 * reads the "#!" line itself and executes the interpreter with the script as its
 * argument, exactly as the kernel would.
 *
 * Build:  gcc -shared -fPIC -O2 -o /usr/local/lib/pyrunner-exec.so \
 *             /usr/local/share/pyrunner/exec-shim.c -ldl
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

extern char **environ;

typedef int (*execve_fn)(const char *, char *const[], char *const[]);
typedef int (*spawn_fn)(pid_t *, const char *, const posix_spawn_file_actions_t *,
                        const posix_spawnattr_t *, char *const[], char *const[]);

/* 1 and the interpreter and its single optional argument when path is a script. */
static int read_shebang(const char *path, char *interp, size_t isz, char *arg, size_t asz) {
    char buf[260];
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, buf, sizeof buf - 1);
    close(fd);
    if (n < 3 || buf[0] != '#' || buf[1] != '!') return 0;
    buf[n] = '\0';
    for (char *q = buf; *q; q++) {
        if (*q == '\n') { *q = '\0'; break; }
    }
    char *p = buf + 2;
    while (*p == ' ' || *p == '\t') p++;
    char *e = p;
    while (*e && *e != ' ' && *e != '\t' && *e != '\r') e++;
    size_t il = (size_t)(e - p);
    if (il == 0 || il >= isz) return 0;
    memcpy(interp, p, il);
    interp[il] = '\0';
    while (*e == ' ' || *e == '\t') e++;
    size_t al = strlen(e);
    while (al > 0 && (e[al - 1] == ' ' || e[al - 1] == '\t' || e[al - 1] == '\r')) al--;
    if (al >= asz) al = asz - 1;
    memcpy(arg, e, al);
    arg[al] = '\0';
    return 1;
}

/* interpreter [arg] script argv[1...] ; the caller frees the result. */
static char **script_argv(const char *interp, const char *arg, const char *path, char *const argv[]) {
    size_t argc = 0;
    if (argv) while (argv[argc]) argc++;
    char **nv = malloc(sizeof(char *) * (argc + 4));
    if (!nv) return NULL;
    size_t k = 0;
    nv[k++] = (char *)interp;
    if (arg[0]) nv[k++] = (char *)arg;
    nv[k++] = (char *)path;
    for (size_t i = 1; i < argc; i++) nv[k++] = argv[i];
    nv[k] = NULL;
    return nv;
}

static int run_execve(const char *path, char *const argv[], char *const envp[]) {
    static execve_fn real;
    if (!real) real = (execve_fn)dlsym(RTLD_NEXT, "execve");
    char interp[256], arg[256];
    if (path && read_shebang(path, interp, sizeof interp, arg, sizeof arg)) {
        char **nv = script_argv(interp, arg, path, argv);
        if (!nv) { errno = ENOMEM; return -1; }
        int rc = real(interp, nv, envp);
        int saved = errno;
        free(nv);
        errno = saved;
        return rc;
    }
    return real(path, argv, envp);
}

int execve(const char *path, char *const argv[], char *const envp[]) {
    return run_execve(path, argv, envp);
}

int execv(const char *path, char *const argv[]) {
    return run_execve(path, argv, environ);
}

int execvpe(const char *file, char *const argv[], char *const envp[]) {
    if (!*file) { errno = ENOENT; return -1; }
    if (strchr(file, '/')) return run_execve(file, argv, envp);
    const char *path = getenv("PATH");
    if (!path) path = "/usr/local/bin:/usr/bin:/bin";
    int denied = 0;
    const char *dir = path;
    for (;;) {
        const char *end = strchr(dir, ':');
        size_t dl = end ? (size_t)(end - dir) : strlen(dir);
        char full[4096];
        if (dl + 1 + strlen(file) + 1 <= sizeof full) {
            if (dl == 0) snprintf(full, sizeof full, "%s", file);
            else snprintf(full, sizeof full, "%.*s/%s", (int)dl, dir, file);
            run_execve(full, argv, envp);
            if (errno == EACCES) denied = 1;
            else if (errno != ENOENT && errno != ENOTDIR && errno != ESTALE &&
                     errno != ENODEV && errno != ETIMEDOUT)
                return -1;
        }
        if (!end) break;
        dir = end + 1;
    }
    errno = denied ? EACCES : ENOENT;
    return -1;
}

int execvp(const char *file, char *const argv[]) {
    return execvpe(file, argv, environ);
}

static char **collect_args(const char *first, va_list ap, size_t *count) {
    size_t cap = 16, n = 0;
    char **v = malloc(sizeof(char *) * cap);
    if (!v) return NULL;
    v[n++] = (char *)first;
    while (v[n - 1]) {
        if (n == cap) {
            cap *= 2;
            char **grown = realloc(v, sizeof(char *) * cap);
            if (!grown) { free(v); return NULL; }
            v = grown;
        }
        v[n++] = va_arg(ap, char *);
    }
    *count = n;
    return v;
}

int execl(const char *path, const char *arg, ...) {
    va_list ap; size_t n;
    va_start(ap, arg);
    char **v = collect_args(arg, ap, &n);
    va_end(ap);
    if (!v) { errno = ENOMEM; return -1; }
    int rc = run_execve(path, v, environ);
    int saved = errno; free(v); errno = saved;
    return rc;
}

int execlp(const char *file, const char *arg, ...) {
    va_list ap; size_t n;
    va_start(ap, arg);
    char **v = collect_args(arg, ap, &n);
    va_end(ap);
    if (!v) { errno = ENOMEM; return -1; }
    int rc = execvpe(file, v, environ);
    int saved = errno; free(v); errno = saved;
    return rc;
}

int execle(const char *path, const char *arg, ...) {
    va_list ap; size_t n;
    va_start(ap, arg);
    char **v = collect_args(arg, ap, &n);
    char *const *envp = v ? va_arg(ap, char *const *) : NULL;
    va_end(ap);
    if (!v) { errno = ENOMEM; return -1; }
    int rc = run_execve(path, v, envp);
    int saved = errno; free(v); errno = saved;
    return rc;
}

static int run_spawn(const char *name, pid_t *pid, const char *path,
                     const posix_spawn_file_actions_t *fa, const posix_spawnattr_t *attr,
                     char *const argv[], char *const envp[]) {
    static spawn_fn real_spawn, real_spawnp;
    spawn_fn *slot = strcmp(name, "posix_spawnp") == 0 ? &real_spawnp : &real_spawn;
    if (!*slot) *slot = (spawn_fn)dlsym(RTLD_NEXT, name);
    char interp[256], arg[256];
    /* posix_spawnp searches PATH itself; only a path with a slash is looked at here. */
    if (path && strchr(path, '/') && read_shebang(path, interp, sizeof interp, arg, sizeof arg)) {
        char **nv = script_argv(interp, arg, path, argv);
        if (!nv) return ENOMEM;
        int rc = (*slot)(pid, interp, fa, attr, nv, envp);
        free(nv);
        return rc;
    }
    return (*slot)(pid, path, fa, attr, argv, envp);
}

int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa,
                const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    return run_spawn("posix_spawn", pid, path, fa, attr, argv, envp);
}

int posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *fa,
                 const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    return run_spawn("posix_spawnp", pid, file, fa, attr, argv, envp);
}
''';
