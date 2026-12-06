// SPDX-License-Identifier: Apache-2.0
/*
 * waffle_loop_init - Early ramdisk pre-init for non-destructive loop-image boot
 * on OnePlus 12 (waffle / SM8650).
 *
 * When booted as PID 1 via rdinit=/system/bin/waffle_loop_init with
 * waffle.loop_boot=1 (default):
 *   1. Waits for the host Linux partition (default PARTNAME=rootfs, i.e. sda15).
 *   2. Mounts it temporarily at /mnt_waffle_host (f2fs, fallback ext4).
 *   3. Attaches raw AOSP images under /mnt_waffle_host/<loop_dir>/
 *      (default "aosp-mainline") to /dev/loop20../dev/loop27 (leaving
 *      loop0..loop19 untouched for Android apexd).
 *   4. Lazy-detaches /mnt_waffle_host (kernel lo_backing_file keeps the backing
 *      filesystem pinned) and tears down temporary /proc, /sys, /dev mounts.
 *   5. execv("/init", {"/init", NULL}) into standard Android first_stage_init.
 *
 * When waffle.loop_boot=0 is specified last on /proc/cmdline, immediately
 * execv("/init", ...) without touching the host partition.
 */

#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/loop.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#define HOST_MOUNT_POINT "/mnt_waffle_host"
#define HOST_DEV_PATH    "/dev/waffle_host_part"
#define LOOP_BASE_INDEX  20
#define ANDROID_SPARSE_MAGIC 0xed26ff3au

struct loop_slot {
    int loop_num;
    const char *filename;
    bool read_only;
    bool required;
};

static const struct loop_slot kSlots[] = {
    { LOOP_BASE_INDEX + 0, "system.img",      true,  true  },
    { LOOP_BASE_INDEX + 1, "vendor.img",      true,  true  },
    { LOOP_BASE_INDEX + 2, "system_ext.img",  true,  true  },
    { LOOP_BASE_INDEX + 3, "product.img",     true,  true  },
    { LOOP_BASE_INDEX + 4, "system_dlkm.img", true,  false },
    { LOOP_BASE_INDEX + 5, "vendor_dlkm.img", true,  false },
    { LOOP_BASE_INDEX + 6, "metadata.img",    false, true  },
    { LOOP_BASE_INDEX + 7, "userdata.img",    false, true  },
};

static int g_kmsg_fd = -1;

static void klog(const char *fmt, ...) {
    char buf[512];
    int prefix_len = snprintf(buf, sizeof(buf), "<6>waffle_loop_init: ");
    if (prefix_len < 0)
        return;

    va_list ap;
    va_start(ap, fmt);
    int msg_len = vsnprintf(buf + prefix_len, sizeof(buf) - (size_t)prefix_len, fmt, ap);
    va_end(ap);
    if (msg_len < 0)
        return;

    size_t total = (size_t)prefix_len + (size_t)msg_len;
    if (total >= sizeof(buf))
        total = sizeof(buf) - 1;

    if (g_kmsg_fd >= 0) {
        ssize_t ignored = write(g_kmsg_fd, buf, total);
        (void)ignored;
    }
}

static void sleep_ms(long ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

static void setup_early_mounts(void) {
    mkdir("/proc", 0555);
    mkdir("/sys", 0555);
    mkdir("/dev", 0755);

    mount("proc", "/proc", "proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
    mount("sysfs", "/sys", "sysfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
    if (mount("devtmpfs", "/dev", "devtmpfs", MS_NOSUID, "mode=0755") != 0) {
        mount("tmpfs", "/dev", "tmpfs", MS_NOSUID, "mode=0755");
    }

    mknod("/dev/kmsg", S_IFCHR | 0600, makedev(1, 11));
    mknod("/dev/null", S_IFCHR | 0666, makedev(1, 3));
    mknod("/dev/loop-control", S_IFCHR | 0600, makedev(10, 237));

    g_kmsg_fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
}

static void teardown_early_mounts(void) {
    if (g_kmsg_fd >= 0) {
        close(g_kmsg_fd);
        g_kmsg_fd = -1;
    }
    umount2("/proc", MNT_DETACH);
    umount2("/sys", MNT_DETACH);
    umount2("/dev", MNT_DETACH);
}

static void parse_cmdline(bool *loop_boot, char *part_name, size_t part_sz,
                          char *loop_dir, size_t dir_sz) {
    *loop_boot = true;
    snprintf(part_name, part_sz, "rootfs");
    snprintf(loop_dir, dir_sz, "aosp-mainline");

    int fd = open("/proc/cmdline", O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return;

    char buf[4096];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0)
        return;
    buf[n] = '\0';

    char *saveptr = NULL;
    for (char *tok = strtok_r(buf, " \t\r\n", &saveptr);
         tok != NULL;
         tok = strtok_r(NULL, " \t\r\n", &saveptr)) {
        if (strcmp(tok, "waffle.loop_boot=0") == 0) {
            *loop_boot = false;
        } else if (strcmp(tok, "waffle.loop_boot=1") == 0) {
            *loop_boot = true;
        } else if (strncmp(tok, "waffle.loop_part=", 17) == 0 && tok[17] != '\0') {
            snprintf(part_name, part_sz, "%s", tok + 17);
        } else if (strncmp(tok, "waffle.loop_dir=", 16) == 0 && tok[16] != '\0') {
            snprintf(loop_dir, dir_sz, "%s", tok + 16);
        }
    }
}

static bool find_partition_by_partname(const char *target_part,
                                       unsigned int *out_major,
                                       unsigned int *out_minor,
                                       char *out_devname, size_t out_sz) {
    DIR *dir = opendir("/sys/class/block");
    if (!dir)
        return false;

    struct dirent *de;
    while ((de = readdir(dir)) != NULL) {
        if (de->d_name[0] == '.')
            continue;

        char uevent_path[256];
        snprintf(uevent_path, sizeof(uevent_path), "/sys/class/block/%s/uevent", de->d_name);
        FILE *f = fopen(uevent_path, "re");
        if (!f)
            continue;

        unsigned int maj = 0, min = 0;
        bool has_maj = false, has_min = false, matched = false;
        char line[256];
        while (fgets(line, sizeof(line), f) != NULL) {
            size_t len = strlen(line);
            while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r'))
                line[--len] = '\0';

            if (strncmp(line, "MAJOR=", 6) == 0) {
                maj = (unsigned int)strtoul(line + 6, NULL, 10);
                has_maj = true;
            } else if (strncmp(line, "MINOR=", 6) == 0) {
                min = (unsigned int)strtoul(line + 6, NULL, 10);
                has_min = true;
            } else if (strncmp(line, "PARTNAME=", 9) == 0) {
                if (strcmp(line + 9, target_part) == 0)
                    matched = true;
            }
        }
        fclose(f);

        if (matched && has_maj && has_min) {
            *out_major = maj;
            *out_minor = min;
            snprintf(out_devname, out_sz, "%s", de->d_name);
            closedir(dir);
            return true;
        }
    }

    closedir(dir);
    return false;
}

static bool read_sysfs_dev(const char *sys_dev_path, unsigned int *maj, unsigned int *min) {
    FILE *f = fopen(sys_dev_path, "re");
    if (!f)
        return false;
    bool ok = (fscanf(f, "%u:%u", maj, min) == 2);
    fclose(f);
    return ok;
}

static bool attach_loop_image(int ctl_fd, const char *img_dir, const struct loop_slot *slot) {
    char img_path[512];
    snprintf(img_path, sizeof(img_path), "%s/%s", img_dir, slot->filename);

    int open_flags = (slot->read_only ? O_RDONLY : O_RDWR) | O_CLOEXEC;
    int img_fd = open(img_path, open_flags);
    if (img_fd < 0) {
        if (!slot->required && errno == ENOENT) {
            klog("optional image %s not present, skipping loop%d\n", img_path, slot->loop_num);
            return true;
        }
        klog("ERROR: failed to open %s: %s\n", img_path, strerror(errno));
        return false;
    }

    uint32_t magic = 0;
    if (pread(img_fd, &magic, sizeof(magic), 0) == (ssize_t)sizeof(magic) &&
        magic == ANDROID_SPARSE_MAGIC) {
        klog("ERROR: %s is an Android sparse image (0xed26ff3a)! Run simg2img / pack-loop-bundle.sh first!\n",
             img_path);
        close(img_fd);
        return false;
    }

    if (ioctl(ctl_fd, LOOP_CTL_ADD, slot->loop_num) < 0 && errno != EEXIST) {
        klog("ERROR: LOOP_CTL_ADD(%d) failed: %s\n", slot->loop_num, strerror(errno));
        close(img_fd);
        return false;
    }

    unsigned int maj = 7, min = (unsigned int)slot->loop_num;
    char sys_dev_path[128];
    snprintf(sys_dev_path, sizeof(sys_dev_path), "/sys/class/block/loop%d/dev", slot->loop_num);
    for (int retry = 0; retry < 40; retry++) {
        if (read_sysfs_dev(sys_dev_path, &maj, &min))
            break;
        sleep_ms(10);
    }

    char loop_path[64];
    snprintf(loop_path, sizeof(loop_path), "/dev/loop%d", slot->loop_num);
    unlink(loop_path);
    if (mknod(loop_path, S_IFBLK | 0600, makedev(maj, min)) != 0) {
        klog("ERROR: mknod(%s, %u:%u) failed: %s\n", loop_path, maj, min, strerror(errno));
        close(img_fd);
        return false;
    }

    int loop_fd = open(loop_path, open_flags);
    if (loop_fd < 0) {
        klog("ERROR: open(%s) failed: %s\n", loop_path, strerror(errno));
        close(img_fd);
        return false;
    }

    if (ioctl(loop_fd, LOOP_SET_FD, img_fd) < 0) {
        klog("ERROR: LOOP_SET_FD(%s <- %s) failed: %s\n", loop_path, img_path, strerror(errno));
        close(loop_fd);
        close(img_fd);
        return false;
    }

    struct loop_info64 li;
    memset(&li, 0, sizeof(li));
    snprintf((char *)li.lo_file_name, sizeof(li.lo_file_name), "%s", slot->filename);
    li.lo_flags = slot->read_only ? LO_FLAGS_READ_ONLY : 0;

    if (ioctl(loop_fd, LOOP_SET_STATUS64, &li) < 0) {
        klog("WARN: LOOP_SET_STATUS64(%s) failed: %s\n", loop_path, strerror(errno));
    }

    close(loop_fd);
    close(img_fd);
    klog("attached %s -> /dev/block/loop%d (%s)\n",
         slot->filename, slot->loop_num, slot->read_only ? "ro" : "rw");
    return true;
}

static bool setup_loop_images(const char *part_name, const char *loop_dir) {
    unsigned int maj = 0, min = 0;
    char devname[64] = {0};
    bool found = false;

    klog("waiting for host partition PARTNAME=%s...\n", part_name);
    for (int i = 0; i < 600; i++) {
        if (find_partition_by_partname(part_name, &maj, &min, devname, sizeof(devname))) {
            found = true;
            break;
        }
        sleep_ms(25);
    }

    if (!found) {
        klog("ERROR: timed out waiting for PARTNAME=%s\n", part_name);
        return false;
    }

    klog("found %s (%u:%u) for PARTNAME=%s\n", devname, maj, min, part_name);
    unlink(HOST_DEV_PATH);
    if (mknod(HOST_DEV_PATH, S_IFBLK | 0600, makedev(maj, min)) != 0) {
        klog("ERROR: mknod(%s) failed: %s\n", HOST_DEV_PATH, strerror(errno));
        return false;
    }

    mkdir(HOST_MOUNT_POINT, 0755);
    if (mount(HOST_DEV_PATH, HOST_MOUNT_POINT, "f2fs", MS_NOATIME, NULL) != 0) {
        klog("f2fs mount failed (%s), trying ext4...\n", strerror(errno));
        if (mount(HOST_DEV_PATH, HOST_MOUNT_POINT, "ext4", MS_NOATIME, NULL) != 0) {
            klog("ERROR: failed to mount %s: %s\n", HOST_DEV_PATH, strerror(errno));
            return false;
        }
    }

    int ctl_fd = open("/dev/loop-control", O_RDWR | O_CLOEXEC);
    if (ctl_fd < 0) {
        klog("ERROR: failed to open /dev/loop-control: %s\n", strerror(errno));
        umount2(HOST_MOUNT_POINT, MNT_DETACH);
        return false;
    }

    char img_dir[384];
    snprintf(img_dir, sizeof(img_dir), "%s/%s", HOST_MOUNT_POINT, loop_dir);

    bool ok = true;
    for (size_t i = 0; i < sizeof(kSlots) / sizeof(kSlots[0]); i++) {
        if (!attach_loop_image(ctl_fd, img_dir, &kSlots[i])) {
            ok = false;
            break;
        }
    }

    close(ctl_fd);
    sync();

    /*
     * Detach host mount point from rootfs namespace. Attached loop devices hold
     * direct kernel struct file references (lo_backing_file), keeping the
     * underlying F2FS/ext4 superblock active until shutdown while leaving
     * ramdisk / clean for Android first_stage_init SwitchRoot().
     */
    if (umount2(HOST_MOUNT_POINT, MNT_DETACH) != 0) {
        klog("WARN: umount2(%s, MNT_DETACH) failed: %s\n", HOST_MOUNT_POINT, strerror(errno));
    }
    rmdir(HOST_MOUNT_POINT);
    unlink(HOST_DEV_PATH);

    return ok;
}

int main(void) {
    setup_early_mounts();

    bool loop_boot = true;
    char part_name[64];
    char loop_dir[128];
    parse_cmdline(&loop_boot, part_name, sizeof(part_name), loop_dir, sizeof(loop_dir));

    if (!loop_boot) {
        klog("waffle.loop_boot=0; chaining directly to /init\n");
    } else if (!setup_loop_images(part_name, loop_dir)) {
        klog("ERROR: loop setup failed; sleeping 5s to flush ramoops before exec /init\n");
        sleep_ms(5000);
    } else {
        klog("all loop images ready; chaining to /init\n");
    }

    teardown_early_mounts();

    char *const init_argv[] = { "/init", NULL };
    execv("/init", init_argv);

    /* Should never return */
    setup_early_mounts();
    klog("FATAL: execv(/init) failed: %s\n", strerror(errno));
    sleep_ms(10000);
    return 1;
}
