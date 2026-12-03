/*
 * 7210-vol-bridge: forwards the Dell Latitude 7210 tablet's side volume/brightness buttons
 * from the EC's i8042 "AT Translated Set 2 keyboard" (raw node /dev/atkbd-vol) to a virtual,
 * non-alphabetic uinput device ("Latitude 7210 Volume Buttons"), so Android keeps the on-screen
 * keyboard while the folio is detached and the buttons still work.
 *
 * Build (static x86_64):  gcc -O2 -static -s -Wall -Wextra -o 7210-vol-bridge 7210-vol-bridge.c
 * Install:                /data/adb/bin/7210-vol-bridge  (started by 60-folio-ime.sh)
 *
 * Dell 7210 EC behaviour (measured): every press = DOWN, a fixed ~489 ms pulse, then UP. If the
 * finger is still down the EC either sends val=2 (no UP) or UP then DOWN again ~60-95 ms later.
 * A new tap during the pulse re-asserts >=160 ms after UP. Forwarding these verbatim makes
 * Android step the volume 2-3 times per tap, so each press is turned into one discrete tap and
 * hold-to-ramp is timed from the ORIGINAL press.
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

enum {
    HOLD_DELAY_MS = 1000,       /* time since original press before ramping starts */
    REPEAT_INTERVAL_MS = 160,
    HOLD_REASSERT_MS = 130      /* DOWN this soon after UP = same physical hold, not a new tap */
};

static volatile sig_atomic_t g_stop = 0;
static void on_sig(int sig) { (void)sig; g_stop = 1; }

static const unsigned short k_allowed_keys[] = {
    KEY_MUTE, KEY_VOLUMEDOWN, KEY_VOLUMEUP, KEY_BRIGHTNESSDOWN, KEY_BRIGHTNESSUP
};
enum { NUM_ALLOWED_KEYS = sizeof(k_allowed_keys) / sizeof(k_allowed_keys[0]) };

static int allowed_key_index(unsigned short code) {
    for (int i = 0; i < NUM_ALLOWED_KEYS; i++)
        if (k_allowed_keys[i] == code) return i;
    return -1;
}

static int64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* Bounded raw-event trace (truncates past 16 KiB) for tuning. */
static void trace_log(int64_t t, unsigned short code, int val, const char *act) {
    const char *path = "/data/local/tmp/7210-vol-events.log";
    struct stat st;
    const char *mode = "a";
    if (stat(path, &st) == 0 && st.st_size > 16384) mode = "w";
    FILE *fp = fopen(path, mode);
    if (!fp) return;
    fprintf(fp, "%lld code=%u val=%d %s\n", (long long)t, code, val, act);
    fclose(fp);
}

static void emit_tap(int ufd, unsigned short code) {
    struct input_event down[2], up[2];
    memset(down, 0, sizeof(down));
    memset(up, 0, sizeof(up));
    down[0].type = EV_KEY; down[0].code = code; down[0].value = 1;
    down[1].type = EV_SYN; down[1].code = SYN_REPORT;
    up[0].type = EV_KEY; up[0].code = code; up[0].value = 0;
    up[1].type = EV_SYN; up[1].code = SYN_REPORT;
    if (write(ufd, down, sizeof(down)) < 0) { }
    if (write(ufd, up, sizeof(up)) < 0) { }
}

int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: %s <evdev-path>\n", argv[0]); return 2; }

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_sig;
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);

    int ifd = open(argv[1], O_RDONLY | O_NONBLOCK);
    if (ifd < 0) { perror("open input"); return 1; }
    (void)ioctl(ifd, EVIOCGRAB, 1);

    int ufd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (ufd < 0) { perror("open /dev/uinput"); close(ifd); return 1; }

    if (ioctl(ufd, UI_SET_EVBIT, EV_KEY) < 0 || ioctl(ufd, UI_SET_EVBIT, EV_SYN) < 0) {
        perror("UI_SET_EVBIT"); close(ufd); close(ifd); return 1;
    }
    for (int i = 0; i < NUM_ALLOWED_KEYS; i++) {
        if (ioctl(ufd, UI_SET_KEYBIT, k_allowed_keys[i]) < 0) {
            perror("UI_SET_KEYBIT"); close(ufd); close(ifd); return 1;
        }
    }

    struct uinput_setup usetup;
    memset(&usetup, 0, sizeof(usetup));
    usetup.id.bustype = BUS_VIRTUAL;
    usetup.id.vendor = 0x1028;
    usetup.id.product = 0x7210;
    usetup.id.version = 1;
    snprintf(usetup.name, UINPUT_MAX_NAME_SIZE, "Latitude 7210 Volume Buttons");
    if (ioctl(ufd, UI_DEV_SETUP, &usetup) < 0 || ioctl(ufd, UI_DEV_CREATE) < 0) {
        perror("UI_DEV_CREATE"); close(ufd); close(ifd); return 1;
    }

    unsigned char key_down[NUM_ALLOWED_KEYS];
    int64_t next_repeat_ms[NUM_ALLOWED_KEYS];
    int64_t last_up_ms[NUM_ALLOWED_KEYS];
    int64_t press_start_ms[NUM_ALLOWED_KEYS];
    memset(key_down, 0, sizeof(key_down));
    memset(next_repeat_ms, 0, sizeof(next_repeat_ms));
    memset(last_up_ms, 0, sizeof(last_up_ms));
    memset(press_start_ms, 0, sizeof(press_start_ms));

    struct pollfd pfd;
    pfd.fd = ifd;
    pfd.events = POLLIN;

    while (!g_stop) {
        int timeout = -1;
        int64_t t = now_ms();
        for (int i = 0; i < NUM_ALLOWED_KEYS; i++) {
            if (!key_down[i]) continue;
            int64_t rem = next_repeat_ms[i] - t;
            if (rem <= 0) {
                emit_tap(ufd, k_allowed_keys[i]);
                trace_log(t, k_allowed_keys[i], 2, "HOLD_REPEAT");
                next_repeat_ms[i] = t + REPEAT_INTERVAL_MS;
                rem = REPEAT_INTERVAL_MS;
            }
            if (timeout < 0 || rem < timeout) timeout = (int)rem;
        }

        int pr = poll(&pfd, 1, timeout);
        if (pr < 0) { if (errno == EINTR) continue; break; }
        if (pr == 0) continue;
        if (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) break;

        if (pfd.revents & POLLIN) {
            struct input_event ev;
            while (!g_stop) {
                ssize_t n = read(ifd, &ev, sizeof(ev));
                if (n != (ssize_t)sizeof(ev)) {
                    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)) break;
                    g_stop = 1;
                    break;
                }
                if (ev.type != EV_KEY) continue;
                int idx = allowed_key_index(ev.code);
                if (idx < 0) continue;

                int64_t now = now_ms();
                if (ev.value == 1 && !key_down[idx]) {
                    key_down[idx] = 1;
                    if (last_up_ms[idx] > 0 && (now - last_up_ms[idx]) < HOLD_REASSERT_MS) {
                        /* same physical hold: keep original press start, no extra tap */
                        int64_t due = press_start_ms[idx] + HOLD_DELAY_MS;
                        next_repeat_ms[idx] = due > now ? due : now;
                        trace_log(now, ev.code, ev.value, "HOLD_CONTINUE");
                    } else {
                        press_start_ms[idx] = now;
                        next_repeat_ms[idx] = now + HOLD_DELAY_MS;
                        emit_tap(ufd, ev.code);
                        trace_log(now, ev.code, ev.value, "EMIT_TAP");
                    }
                } else if (ev.value == 0 && key_down[idx]) {
                    key_down[idx] = 0;
                    last_up_ms[idx] = now;
                    trace_log(now, ev.code, ev.value, "KEY_UP");
                } else {
                    trace_log(now, ev.code, ev.value, "IGNORE");
                }
            }
        }
    }

    (void)ioctl(ufd, UI_DEV_DESTROY);
    close(ufd);
    (void)ioctl(ifd, EVIOCGRAB, 0);
    close(ifd);
    return 0;
}
