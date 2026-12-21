#define _GNU_SOURCE
#define _LARGEFILE64_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <unistd.h>

#define VIRTUAL_SDA_SIZE      42949672960LL
#define SECTOR56_OFFSET       28672LL
#define SECTOR56_SIZE         512LL
#define SECTOR56_PATH         "/system/crack/sector56.bin"
#define HDIO_GET_IDENTITY_REQ 0x030dUL

static uint8_t sda_sector56[512];
static int sda_sector56_loaded = 0;
static char saved_ld_preload[512];

static pthread_mutex_t sda_mu = PTHREAD_MUTEX_INITIALIZER;
static int sda_vfd = -1;
static off64_t sda_pos = 0;

static ssize_t (*real_readlink)(const char *, char *, size_t) = NULL;
static ssize_t (*real_readlinkat)(int, const char *, char *, size_t) = NULL;
static int (*real_execve)(const char *, char *const[], char *const[]) = NULL;
static int (*real_open)(const char *, int, ...) = NULL;
static int (*real_open64)(const char *, int, ...) = NULL;
static off_t (*real_lseek)(int, off_t, int) = NULL;
static off64_t (*real_lseek64)(int, off64_t, int) = NULL;
static ssize_t (*real_read)(int, void *, size_t) = NULL;
static ssize_t (*real_pread)(int, void *, size_t, off_t) = NULL;
static ssize_t (*real_pread64)(int, void *, size_t, off64_t) = NULL;
static ssize_t (*real_write)(int, const void *, size_t) = NULL;
static int (*real_ioctl)(int, unsigned long, ...) = NULL;
static int (*real_close)(int) = NULL;

static void load_sector56(void)
{
    if (!real_open || !real_read || !real_close)
        return;
    int fd = real_open(SECTOR56_PATH, O_RDONLY);
    if (fd < 0)
        return;
    size_t total = 0;
    while (total < sizeof(sda_sector56)) {
        ssize_t n = real_read(fd, sda_sector56 + total, sizeof(sda_sector56) - total);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        if (n == 0)
            break;
        total += (size_t)n;
    }
    real_close(fd);
    if (total == sizeof(sda_sector56))
        sda_sector56_loaded = 1;
}

__attribute__((constructor))
static void compat_hook_init(void)
{
    real_readlink = dlsym(RTLD_NEXT, "readlink");
    real_readlinkat = dlsym(RTLD_NEXT, "readlinkat");
    real_execve = dlsym(RTLD_NEXT, "execve");
    real_open = dlsym(RTLD_NEXT, "open");
    real_open64 = dlsym(RTLD_NEXT, "open64");
    real_lseek = dlsym(RTLD_NEXT, "lseek");
    real_lseek64 = dlsym(RTLD_NEXT, "lseek64");
    real_read = dlsym(RTLD_NEXT, "read");
    real_pread = dlsym(RTLD_NEXT, "pread");
    real_pread64 = dlsym(RTLD_NEXT, "pread64");
    real_write = dlsym(RTLD_NEXT, "write");
    real_ioctl = dlsym(RTLD_NEXT, "ioctl");
    real_close = dlsym(RTLD_NEXT, "close");

    const char *lp = getenv("LD_PRELOAD");
    if (lp && lp[0] != '\0') {
        strncpy(saved_ld_preload, lp, sizeof(saved_ld_preload) - 1);
        saved_ld_preload[sizeof(saved_ld_preload) - 1] = '\0';
    }

    load_sector56();
}

/* Hook 1: Spoof uname() for MicroDog 4.0 challenge hashes */
int uname(struct utsname *buf)
{
    if (!buf)
        return -1;
    memset(buf, 0, sizeof(*buf));
    strcpy(buf->sysname, "Linux");
    strcpy(buf->nodename, "infinity");
    strcpy(buf->release, "2.6.32-5-686");
    strcpy(buf->version, "#1 SMP Mon Jan 16 16:04:25 UTC 2012");
    strcpy(buf->machine, "i686");
    return 0;
}

/* Hook 2: Guard StepMania MemoryCardWorker against short/non-USB /sys/block/<dev> symlinks */
static int should_hide_sysblock_link(const char *path, const char *buf, ssize_t ret)
{
    if (ret <= 0 || !path || strncmp(path, "/sys/block/", 11) != 0)
        return 0;
    if (strchr(path + 11, '/') != NULL)
        return 0;
    int slashes = 0;
    int has_usb = 0;
    for (ssize_t i = 0; i < ret; i++) {
        if (buf[i] == '/')
            slashes++;
        if (i + 4 <= ret && memcmp(buf + i, "/usb", 4) == 0)
            has_usb = 1;
    }
    return (!has_usb || slashes < 7);
}

ssize_t readlink(const char *path, char *buf, size_t bufsiz)
{
    if (!real_readlink)
        real_readlink = dlsym(RTLD_NEXT, "readlink");
    ssize_t ret = real_readlink(path, buf, bufsiz);
    if (should_hide_sysblock_link(path, buf, ret)) {
        errno = EINVAL;
        return -1;
    }
    return ret;
}

ssize_t readlinkat(int dirfd, const char *path, char *buf, size_t bufsiz)
{
    if (!real_readlinkat)
        real_readlinkat = dlsym(RTLD_NEXT, "readlinkat");
    ssize_t ret = real_readlinkat(dirfd, path, buf, bufsiz);
    if (should_hide_sysblock_link(path, buf, ret)) {
        errno = EINVAL;
        return -1;
    }
    return ret;
}

/* Hook 3: Virtualize /dev/sda sector 56 + HDIO_GET_IDENTITY without touching physical disk */
static void fill_virtual_sda(void *buf, size_t count, off64_t offset)
{
    if (!buf || count == 0)
        return;
    memset(buf, 0, count);
    if (offset < 0)
        return;
    off64_t req_start = offset;
    off64_t req_end = offset + (off64_t)count;
    off64_t s_start = SECTOR56_OFFSET;
    off64_t s_end = SECTOR56_OFFSET + SECTOR56_SIZE;
    off64_t ov_start = req_start > s_start ? req_start : s_start;
    off64_t ov_end = req_end < s_end ? req_end : s_end;
    if (ov_start < ov_end) {
        memcpy((uint8_t *)buf + (ov_start - req_start),
               sda_sector56 + (ov_start - s_start),
               (size_t)(ov_end - ov_start));
    }
}

int open(const char *pathname, int flags, ...)
{
    mode_t mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (!real_open)
        real_open = dlsym(RTLD_NEXT, "open");
    if (pathname && sda_sector56_loaded && strcmp(pathname, "/dev/sda") == 0) {
        int fd = real_open("/dev/null", O_RDWR);
        if (fd >= 0) {
            pthread_mutex_lock(&sda_mu);
            sda_vfd = fd;
            sda_pos = 0;
            pthread_mutex_unlock(&sda_mu);
        }
        return fd;
    }
    return (flags & O_CREAT) ? real_open(pathname, flags, mode) : real_open(pathname, flags);
}

int open64(const char *pathname, int flags, ...)
{
    mode_t mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (!real_open64)
        real_open64 = dlsym(RTLD_NEXT, "open64");
    if (pathname && sda_sector56_loaded && strcmp(pathname, "/dev/sda") == 0) {
        int fd = real_open64("/dev/null", O_RDWR);
        if (fd >= 0) {
            pthread_mutex_lock(&sda_mu);
            sda_vfd = fd;
            sda_pos = 0;
            pthread_mutex_unlock(&sda_mu);
        }
        return fd;
    }
    return (flags & O_CREAT) ? real_open64(pathname, flags, mode) : real_open64(pathname, flags);
}

static off64_t virtual_lseek_locked(off64_t offset, int whence)
{
    off64_t newpos = sda_pos;
    if (whence == SEEK_SET)
        newpos = offset;
    else if (whence == SEEK_CUR)
        newpos = sda_pos + offset;
    else if (whence == SEEK_END)
        newpos = VIRTUAL_SDA_SIZE + offset;
    else {
        errno = EINVAL;
        return -1;
    }
    if (newpos < 0) {
        errno = EINVAL;
        return -1;
    }
    sda_pos = newpos;
    return sda_pos;
}

off_t lseek(int fd, off_t offset, int whence)
{
    if (!real_lseek)
        real_lseek = dlsym(RTLD_NEXT, "lseek");
    pthread_mutex_lock(&sda_mu);
    if (fd >= 0 && fd == sda_vfd) {
        off64_t r = virtual_lseek_locked((off64_t)offset, whence);
        pthread_mutex_unlock(&sda_mu);
        return (off_t)r;
    }
    pthread_mutex_unlock(&sda_mu);
    return real_lseek(fd, offset, whence);
}

off64_t lseek64(int fd, off64_t offset, int whence)
{
    if (!real_lseek64)
        real_lseek64 = dlsym(RTLD_NEXT, "lseek64");
    pthread_mutex_lock(&sda_mu);
    if (fd >= 0 && fd == sda_vfd) {
        off64_t r = virtual_lseek_locked(offset, whence);
        pthread_mutex_unlock(&sda_mu);
        return r;
    }
    pthread_mutex_unlock(&sda_mu);
    return real_lseek64(fd, offset, whence);
}

ssize_t read(int fd, void *buf, size_t count)
{
    if (!real_read)
        real_read = dlsym(RTLD_NEXT, "read");
    pthread_mutex_lock(&sda_mu);
    if (fd >= 0 && fd == sda_vfd) {
        fill_virtual_sda(buf, count, sda_pos);
        sda_pos += (off64_t)count;
        pthread_mutex_unlock(&sda_mu);
        return (ssize_t)count;
    }
    pthread_mutex_unlock(&sda_mu);
    return real_read(fd, buf, count);
}

ssize_t pread(int fd, void *buf, size_t count, off_t offset)
{
    if (!real_pread)
        real_pread = dlsym(RTLD_NEXT, "pread");
    pthread_mutex_lock(&sda_mu);
    if (fd >= 0 && fd == sda_vfd) {
        fill_virtual_sda(buf, count, (off64_t)offset);
        pthread_mutex_unlock(&sda_mu);
        return (ssize_t)count;
    }
    pthread_mutex_unlock(&sda_mu);
    return real_pread(fd, buf, count, offset);
}

ssize_t pread64(int fd, void *buf, size_t count, off64_t offset)
{
    if (!real_pread64)
        real_pread64 = dlsym(RTLD_NEXT, "pread64");
    pthread_mutex_lock(&sda_mu);
    if (fd >= 0 && fd == sda_vfd) {
        fill_virtual_sda(buf, count, offset);
        pthread_mutex_unlock(&sda_mu);
        return (ssize_t)count;
    }
    pthread_mutex_unlock(&sda_mu);
    return real_pread64(fd, buf, count, offset);
}

ssize_t write(int fd, const void *buf, size_t count)
{
    if (!real_write)
        real_write = dlsym(RTLD_NEXT, "write");
    pthread_mutex_lock(&sda_mu);
    if (fd >= 0 && fd == sda_vfd) {
        sda_pos += (off64_t)count;
        pthread_mutex_unlock(&sda_mu);
        return (ssize_t)count;
    }
    pthread_mutex_unlock(&sda_mu);
    return real_write(fd, buf, count);
}

int ioctl(int fd, unsigned long request, ...)
{
    va_list ap;
    va_start(ap, request);
    void *arg = va_arg(ap, void *);
    va_end(ap);

    if (!real_ioctl)
        real_ioctl = dlsym(RTLD_NEXT, "ioctl");
    pthread_mutex_lock(&sda_mu);
    int is_sda = (fd >= 0 && fd == sda_vfd);
    pthread_mutex_unlock(&sda_mu);

    if (is_sda && request == HDIO_GET_IDENTITY_REQ) {
        if (!arg) {
            errno = EFAULT;
            return -1;
        }
        uint8_t *id = (uint8_t *)arg;
        memset(id, 0, 512);
        id[0] = 0x40;
        id[1] = 0x00;
        /* Serial number (20 bytes) at offset 20 */
        memcpy(id + 20, sda_sector56 + 0x40, 20);
        /* Firmware revision (8 bytes) at offset 46 */
        memcpy(id + 46, sda_sector56 + 0x54, 8);
        /* Model number (40 bytes: 36 bytes from sector56[0x5c..0x7f] + 4 spaces) at offset 54 */
        memcpy(id + 54, sda_sector56 + 0x5c, 36);
        memset(id + 90, ' ', 4);
        return 0;
    }
    return real_ioctl(fd, request, arg);
}

int close(int fd)
{
    if (!real_close)
        real_close = dlsym(RTLD_NEXT, "close");
    pthread_mutex_lock(&sda_mu);
    if (fd >= 0 && fd == sda_vfd) {
        sda_vfd = -1;
        sda_pos = 0;
    }
    pthread_mutex_unlock(&sda_mu);
    return real_close(fd);
}

/* Hook 4: Preserve LD_PRELOAD when StepMania crash handler re-execs /proc/self/exe */
int execve(const char *pathname, char *const argv[], char *const envp[])
{
    if (!real_execve)
        real_execve = dlsym(RTLD_NEXT, "execve");
    if (pathname && strcmp(pathname, "/proc/self/exe") == 0) {
        int has_preload = 0;
        int count = 0;
        char *new_env[256];
        char preload_entry[544];
        if (envp) {
            for (; envp[count] && count < 254; count++) {
                new_env[count] = envp[count];
                if (strncmp(envp[count], "LD_PRELOAD=", 11) == 0)
                    has_preload = 1;
            }
        }
        if (!has_preload) {
            if (saved_ld_preload[0] != '\0') {
                snprintf(preload_entry, sizeof(preload_entry), "LD_PRELOAD=%s", saved_ld_preload);
            } else {
                strcpy(preload_entry, "LD_PRELOAD=/system/crack/uname_hook.so");
            }
            new_env[count++] = preload_entry;
            new_env[count] = NULL;
            return real_execve(pathname, argv, new_env);
        }
    }
    return real_execve(pathname, argv, envp);
}
