#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>
#include <usb.h>

#define PIUIO_VID 0x0547
#define PIUIO_PID 0x1002
#define PIUIO_REQ 0xAE
#define MAX_KBD_FDS 16
#define EVENT_SCAN_MAX 64
#define PIUIO_STEP_NS 250000L       /* 250 us per 0xC0 -> 1.000 ms per 4-mux scan (1000 Hz) */
#define PIUIO_MAX_LAG_NS 5000000L   /* Reset pacing clock if paused > 5 ms */

#define BITS_PER_LONG (sizeof(unsigned long) * 8)
#define NLONGS(nbits) (((nbits) + BITS_PER_LONG - 1) / BITS_PER_LONG)
#define TEST_BIT(bit, arr) (((arr)[(bit) / BITS_PER_LONG] >> ((bit) % BITS_PER_LONG)) & 1UL)

/* Exported libusb-0.1 global */
struct usb_bus *usb_busses = NULL;

/* Static fake PIUIO USB hierarchy */
static struct usb_interface_descriptor fake_altsetting;
static struct usb_interface fake_iface;
static struct usb_config_descriptor fake_config;
static struct usb_device fake_dev;
static struct usb_bus fake_bus;
static int fake_handle_tag = 0x50495549; /* "PIUI" */
static int fake_inited = 0;

/* Lock-free active-low 8-byte PIUIO state published by the background evdev thread */
static uint64_t g_piuio_state = ~0ULL;

/* Background evdev reader thread state (only touched by reader thread) */
struct kbd_slot {
    int fd;
    int event_idx;
    uint8_t key_down[256];
};

static struct kbd_slot g_kbds[MAX_KBD_FDS];
static int g_kbd_count = 0;
static pthread_once_t g_reader_once = PTHREAD_ONCE_INIT;

/* PIUIO mux & pacing state (touched only on usb_control_msg polling thread) */
static uint8_t g_last_mux = 0;
static uint64_t g_cycle_snap = ~0ULL;
static int g_cycle_inited = 0;
static struct timespec g_next_tick = {0, 0};

/* Saved real libusb-0.1 pointers */
static void (*real_usb_init)(void) = NULL;
static int (*real_usb_find_busses)(void) = NULL;
static int (*real_usb_find_devices)(void) = NULL;
static struct usb_bus *(*real_usb_get_busses)(void) = NULL;
static usb_dev_handle *(*real_usb_open)(struct usb_device *) = NULL;
static int (*real_usb_close)(usb_dev_handle *) = NULL;
static int (*real_usb_reset)(usb_dev_handle *) = NULL;
static int (*real_usb_set_configuration)(usb_dev_handle *, int) = NULL;
static int (*real_usb_claim_interface)(usb_dev_handle *, int) = NULL;
static int (*real_usb_release_interface)(usb_dev_handle *, int) = NULL;
static int (*real_usb_set_altinterface)(usb_dev_handle *, int) = NULL;
static int (*real_usb_control_msg)(usb_dev_handle *, int, int, int, int, char *, int, int) = NULL;

static void resolve_real_syms(void)
{
    if (!real_usb_init)
        real_usb_init = dlsym(RTLD_NEXT, "usb_init");
    if (!real_usb_find_busses)
        real_usb_find_busses = dlsym(RTLD_NEXT, "usb_find_busses");
    if (!real_usb_find_devices)
        real_usb_find_devices = dlsym(RTLD_NEXT, "usb_find_devices");
    if (!real_usb_get_busses)
        real_usb_get_busses = dlsym(RTLD_NEXT, "usb_get_busses");
    if (!real_usb_open)
        real_usb_open = dlsym(RTLD_NEXT, "usb_open");
    if (!real_usb_close)
        real_usb_close = dlsym(RTLD_NEXT, "usb_close");
    if (!real_usb_reset)
        real_usb_reset = dlsym(RTLD_NEXT, "usb_reset");
    if (!real_usb_set_configuration)
        real_usb_set_configuration = dlsym(RTLD_NEXT, "usb_set_configuration");
    if (!real_usb_claim_interface)
        real_usb_claim_interface = dlsym(RTLD_NEXT, "usb_claim_interface");
    if (!real_usb_release_interface)
        real_usb_release_interface = dlsym(RTLD_NEXT, "usb_release_interface");
    if (!real_usb_set_altinterface)
        real_usb_set_altinterface = dlsym(RTLD_NEXT, "usb_set_altinterface");
    if (!real_usb_control_msg)
        real_usb_control_msg = dlsym(RTLD_NEXT, "usb_control_msg");
}

static void init_fake_piuio(void)
{
    if (fake_inited)
        return;

    memset(&fake_altsetting, 0, sizeof(fake_altsetting));
    fake_altsetting.bLength = USB_DT_INTERFACE_SIZE;
    fake_altsetting.bDescriptorType = USB_DT_INTERFACE;
    fake_altsetting.bInterfaceNumber = 0;
    fake_altsetting.bAlternateSetting = 0;
    fake_altsetting.bNumEndpoints = 0;
    fake_altsetting.bInterfaceClass = USB_CLASS_VENDOR_SPEC;

    memset(&fake_iface, 0, sizeof(fake_iface));
    fake_iface.altsetting = &fake_altsetting;
    fake_iface.num_altsetting = 1;

    memset(&fake_config, 0, sizeof(fake_config));
    fake_config.bLength = USB_DT_CONFIG_SIZE;
    fake_config.bDescriptorType = USB_DT_CONFIG;
    fake_config.bNumInterfaces = 1;
    fake_config.bConfigurationValue = 1;
    fake_config.interface = &fake_iface;

    memset(&fake_dev, 0, sizeof(fake_dev));
    snprintf(fake_dev.filename, sizeof(fake_dev.filename), "001");
    fake_dev.descriptor.bLength = USB_DT_DEVICE_SIZE;
    fake_dev.descriptor.bDescriptorType = USB_DT_DEVICE;
    fake_dev.descriptor.bcdUSB = 0x0200;
    fake_dev.descriptor.idVendor = PIUIO_VID;
    fake_dev.descriptor.idProduct = PIUIO_PID;
    fake_dev.descriptor.bNumConfigurations = 1;
    fake_dev.config = &fake_config;
    fake_dev.devnum = 1;
    fake_dev.bus = &fake_bus;

    memset(&fake_bus, 0, sizeof(fake_bus));
    snprintf(fake_bus.dirname, sizeof(fake_bus.dirname), "001");
    fake_bus.devices = &fake_dev;

    fake_inited = 1;
}

static int is_fake_dev(struct usb_device *dev)
{
    return dev == &fake_dev;
}

static int is_fake_handle(usb_dev_handle *h)
{
    return h == (usb_dev_handle *)&fake_handle_tag;
}

static void inject_fake_device(void)
{
    init_fake_piuio();

    struct usb_bus *head = real_usb_get_busses ? real_usb_get_busses() : NULL;
    if (!head) {
        fake_dev.next = NULL;
        fake_dev.prev = NULL;
        fake_dev.bus = &fake_bus;
        fake_bus.next = NULL;
        fake_bus.prev = NULL;
        fake_bus.devices = &fake_dev;
        usb_busses = &fake_bus;
        return;
    }

    for (struct usb_bus *b = head; b != NULL; b = b->next) {
        for (struct usb_device *d = b->devices; d != NULL; d = d->next) {
            if (d == &fake_dev) {
                usb_busses = head;
                return;
            }
        }
    }

    fake_dev.prev = NULL;
    fake_dev.next = head->devices;
    fake_dev.bus = head;
    if (head->devices)
        head->devices->prev = &fake_dev;
    head->devices = &fake_dev;
    usb_busses = head;
}

static void publish_piuio_state(void)
{
    uint8_t out[8];
    memset(out, 0xFF, sizeof(out));

    for (int i = 0; i < g_kbd_count; i++) {
        const uint8_t *kd = g_kbds[i].key_down;

        /* P1 panels -> byte 0 (active-low) */
        if (kd[KEY_Q]) out[0] &= (uint8_t)~0x01; /* UL */
        if (kd[KEY_E]) out[0] &= (uint8_t)~0x02; /* UR */
        if (kd[KEY_S]) out[0] &= (uint8_t)~0x04; /* CN */
        if (kd[KEY_Z]) out[0] &= (uint8_t)~0x08; /* DL */
        if (kd[KEY_C]) out[0] &= (uint8_t)~0x10; /* DR */

        /* P2 panels -> byte 2 (active-low: Numpad + TKL U/O/J/M/.) */
        if (kd[KEY_KP7] || kd[KEY_U])   out[2] &= (uint8_t)~0x01; /* UL */
        if (kd[KEY_KP9] || kd[KEY_O])   out[2] &= (uint8_t)~0x02; /* UR */
        if (kd[KEY_KP5] || kd[KEY_J])   out[2] &= (uint8_t)~0x04; /* CN */
        if (kd[KEY_KP1] || kd[KEY_M])   out[2] &= (uint8_t)~0x08; /* DL */
        if (kd[KEY_KP3] || kd[KEY_DOT]) out[2] &= (uint8_t)~0x10; /* DR */

        /* Cabinet / operator buttons -> byte 1 (active-low) */
        if (kd[KEY_F2])               out[1] &= (uint8_t)~0x02; /* Test */
        if (kd[KEY_F1] || kd[KEY_5])  out[1] &= (uint8_t)~0x04; /* Coin 1 */
        if (kd[KEY_F3] || kd[KEY_9])  out[1] &= (uint8_t)~0x40; /* Service */
        if (kd[KEY_F4])               out[1] &= (uint8_t)~0x80; /* Clear */

        /* Coin 2 -> byte 3 (active-low) */
        if (kd[KEY_6])                out[3] &= (uint8_t)~0x04; /* Coin 2 */
    }

    uint64_t packed;
    memcpy(&packed, out, sizeof(packed));
    __atomic_store_n(&g_piuio_state, packed, __ATOMIC_RELEASE);
}

static int is_event_open(int event_idx)
{
    for (int i = 0; i < g_kbd_count; i++) {
        if (g_kbds[i].event_idx == event_idx)
            return 1;
    }
    return 0;
}

static void sync_slot_keys(struct kbd_slot *slot)
{
    memset(slot->key_down, 0, sizeof(slot->key_down));
    unsigned long pressed[NLONGS(KEY_MAX + 1)];
    memset(pressed, 0, sizeof(pressed));
    if (ioctl(slot->fd, EVIOCGKEY(sizeof(pressed)), pressed) >= 0) {
        for (int k = 0; k < 256; k++) {
            if (TEST_BIT(k, pressed))
                slot->key_down[k] = 1;
        }
    }
}

static void scan_new_keyboards(void)
{
    char path[64];
    unsigned long evbits[NLONGS(EV_MAX + 1)];
    unsigned long keybits[NLONGS(KEY_MAX + 1)];
    int added = 0;

    for (int i = 0; i < EVENT_SCAN_MAX && g_kbd_count < MAX_KBD_FDS; i++) {
        if (is_event_open(i))
            continue;

        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0)
            continue;

        memset(evbits, 0, sizeof(evbits));
        memset(keybits, 0, sizeof(keybits));
        if (ioctl(fd, EVIOCGBIT(0, sizeof(evbits)), evbits) >= 0 &&
            TEST_BIT(EV_KEY, evbits) &&
            ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(keybits)), keybits) >= 0 &&
            TEST_BIT(KEY_Q, keybits) && TEST_BIT(KEY_S, keybits)) {
            struct kbd_slot *slot = &g_kbds[g_kbd_count++];
            slot->fd = fd;
            slot->event_idx = i;
            sync_slot_keys(slot);
            added = 1;
        } else {
            close(fd);
        }
    }

    if (added)
        publish_piuio_state();
}

static void close_kbd_slot(int slot_idx)
{
    if (slot_idx < 0 || slot_idx >= g_kbd_count)
        return;
    if (g_kbds[slot_idx].fd >= 0)
        close(g_kbds[slot_idx].fd);
    for (int j = slot_idx; j < g_kbd_count - 1; j++)
        g_kbds[j] = g_kbds[j + 1];
    g_kbd_count--;
    memset(&g_kbds[g_kbd_count], 0, sizeof(g_kbds[g_kbd_count]));
    g_kbds[g_kbd_count].fd = -1;
    g_kbds[g_kbd_count].event_idx = -1;
}

static void *kbd_reader_thread(void *arg)
{
    (void)arg;

    int ino_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (ino_fd >= 0)
        inotify_add_watch(ino_fd, "/dev/input", IN_CREATE | IN_ATTRIB);

    scan_new_keyboards();
    publish_piuio_state();

    struct pollfd pfds[1 + MAX_KBD_FDS];
    int slot_map[1 + MAX_KBD_FDS];

    for (;;) {
        int nfds = 0;
        int ino_pidx = -1;
        if (ino_fd >= 0) {
            ino_pidx = nfds;
            pfds[nfds].fd = ino_fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            slot_map[nfds] = -1;
            nfds++;
        }

        for (int i = 0; i < g_kbd_count; i++) {
            pfds[nfds].fd = g_kbds[i].fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            slot_map[nfds] = i;
            nfds++;
        }

        int timeout_ms = (g_kbd_count == 0) ? 1000 : 5000;
        int rc = poll(pfds, (nfds_t)nfds, timeout_ms);
        if (rc < 0) {
            if (errno == EINTR)
                continue;
            struct timespec ts = {0, 50000000L};
            nanosleep(&ts, NULL);
            continue;
        }

        int need_scan = (g_kbd_count == 0 && rc == 0);
        int state_changed = 0;
        int dead_flags[MAX_KBD_FDS];
        memset(dead_flags, 0, sizeof(dead_flags));

        if (ino_pidx >= 0 && (pfds[ino_pidx].revents & POLLIN)) {
            char buf[512];
            while (read(ino_fd, buf, sizeof(buf)) > 0) {
                /* drain inotify queue */
            }
            need_scan = 1;
        }

        for (int p = 0; p < nfds; p++) {
            int s = slot_map[p];
            if (s < 0)
                continue;

            short rev = pfds[p].revents;
            if (rev & (POLLERR | POLLHUP | POLLNVAL)) {
                dead_flags[s] = 1;
                continue;
            }
            if (!(rev & POLLIN))
                continue;

            struct input_event evs[32];
            for (;;) {
                ssize_t n = read(g_kbds[s].fd, evs, sizeof(evs));
                if (n < 0) {
                    if (errno == EAGAIN || errno == EWOULDBLOCK)
                        break;
                    if (errno == EINTR)
                        continue;
                    if (errno == ENODEV || errno == EIO)
                        dead_flags[s] = 1;
                    break;
                }
                if (n == 0) {
                    dead_flags[s] = 1;
                    break;
                }

                size_t count = (size_t)n / sizeof(struct input_event);
                for (size_t k = 0; k < count; k++) {
                    if (evs[k].type == EV_KEY && evs[k].code < 256) {
                        uint8_t prev = g_kbds[s].key_down[evs[k].code];
                        uint8_t next = (evs[k].value == 0) ? 0 : 1; /* 1=press, 2=repeat keep down */
                        if (next != prev) {
                            g_kbds[s].key_down[evs[k].code] = next;
                            state_changed = 1;
                        }
                    }
                }
            }
        }

        int removed = 0;
        for (int s = g_kbd_count - 1; s >= 0; s--) {
            if (dead_flags[s]) {
                close_kbd_slot(s);
                removed = 1;
                need_scan = 1;
            }
        }

        if (state_changed || removed)
            publish_piuio_state();

        if (need_scan)
            scan_new_keyboards();
    }

    return NULL;
}

static void start_reader_once_fn(void)
{
    for (int i = 0; i < MAX_KBD_FDS; i++) {
        g_kbds[i].fd = -1;
        g_kbds[i].event_idx = -1;
    }

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t th;
    if (pthread_create(&th, &attr, kbd_reader_thread, NULL) != 0)
        fprintf(stderr, "piuio_kbd_hook: failed to start evdev thread: %s\n", strerror(errno));
    pthread_attr_destroy(&attr);
}

static void ensure_reader_started(void)
{
    pthread_once(&g_reader_once, start_reader_once_fn);
}

static void pace_piuio_poll(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);

    int64_t diff_ns = (int64_t)(now.tv_sec - g_next_tick.tv_sec) * 1000000000LL +
                      (int64_t)(now.tv_nsec - g_next_tick.tv_nsec);
    if (g_next_tick.tv_sec == 0 || diff_ns > PIUIO_MAX_LAG_NS) {
        g_next_tick = now;
    }

    g_next_tick.tv_nsec += PIUIO_STEP_NS;
    if (g_next_tick.tv_nsec >= 1000000000L) {
        g_next_tick.tv_sec += 1;
        g_next_tick.tv_nsec -= 1000000000L;
    }

    while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &g_next_tick, NULL) == EINTR) {
        /* continue until deadline */
    }
}

__attribute__((constructor))
static void piuio_kbd_ctor(void)
{
    resolve_real_syms();
    init_fake_piuio();
    ensure_reader_started();
    fprintf(stderr, "piuio_kbd_hook: loaded (Keyboard -> Virtual PIUIO 0547:1002, 1000Hz evdev thread)\n");
}

void usb_init(void)
{
    resolve_real_syms();
    init_fake_piuio();
    if (real_usb_init)
        real_usb_init();
}

int usb_find_busses(void)
{
    resolve_real_syms();
    int rc = real_usb_find_busses ? real_usb_find_busses() : 0;
    inject_fake_device();
    return rc > 0 ? rc : 1;
}

int usb_find_devices(void)
{
    resolve_real_syms();
    int rc = real_usb_find_devices ? real_usb_find_devices() : 0;
    inject_fake_device();
    return rc > 0 ? rc + 1 : 1;
}

struct usb_bus *usb_get_busses(void)
{
    resolve_real_syms();
    inject_fake_device();
    return usb_busses;
}

usb_dev_handle *usb_open(struct usb_device *dev)
{
    resolve_real_syms();
    ensure_reader_started();
    if (is_fake_dev(dev) ||
        (dev && dev->descriptor.idVendor == PIUIO_VID && dev->descriptor.idProduct == PIUIO_PID && dev == &fake_dev)) {
        return (usb_dev_handle *)&fake_handle_tag;
    }
    return real_usb_open ? real_usb_open(dev) : NULL;
}

int usb_close(usb_dev_handle *dev)
{
    resolve_real_syms();
    if (is_fake_handle(dev))
        return 0;
    return real_usb_close ? real_usb_close(dev) : 0;
}

int usb_reset(usb_dev_handle *dev)
{
    resolve_real_syms();
    if (is_fake_handle(dev))
        return 0;
    return real_usb_reset ? real_usb_reset(dev) : 0;
}

int usb_set_configuration(usb_dev_handle *dev, int configuration)
{
    resolve_real_syms();
    if (is_fake_handle(dev))
        return 0;
    return real_usb_set_configuration ? real_usb_set_configuration(dev, configuration) : 0;
}

int usb_claim_interface(usb_dev_handle *dev, int interface)
{
    resolve_real_syms();
    if (is_fake_handle(dev))
        return 0;
    return real_usb_claim_interface ? real_usb_claim_interface(dev, interface) : 0;
}

int usb_release_interface(usb_dev_handle *dev, int interface)
{
    resolve_real_syms();
    if (is_fake_handle(dev))
        return 0;
    return real_usb_release_interface ? real_usb_release_interface(dev, interface) : 0;
}

int usb_set_altinterface(usb_dev_handle *dev, int alternate)
{
    resolve_real_syms();
    if (is_fake_handle(dev))
        return 0;
    return real_usb_set_altinterface ? real_usb_set_altinterface(dev, alternate) : 0;
}

int usb_control_msg(usb_dev_handle *dev, int requesttype, int request,
                    int value, int index, char *bytes, int size, int timeout)
{
    resolve_real_syms();
    if (is_fake_handle(dev)) {
        if (request == PIUIO_REQ && size == 8 && bytes != NULL) {
            if (requesttype == 0x40) {
                g_last_mux = ((uint8_t)bytes[0]) & 0x03;
                return 8;
            }
            if (requesttype == 0xC0) {
                ensure_reader_started();
                if (g_last_mux == 0 || !g_cycle_inited) {
                    g_cycle_snap = __atomic_load_n(&g_piuio_state, __ATOMIC_ACQUIRE);
                    g_cycle_inited = 1;
                }
                memcpy(bytes, &g_cycle_snap, 8);
                pace_piuio_poll();
                return 8;
            }
        }
        return size;
    }
    return real_usb_control_msg
        ? real_usb_control_msg(dev, requesttype, request, value, index, bytes, size, timeout)
        : -1;
}
