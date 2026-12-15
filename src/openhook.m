// openhook.m —— 在 dylib 内用 fishhook 重绑定 open/openat
//
// 背景：Tailscale 1.102 用硬编码路径直接 open() 读 Base.lproj/Localizable.strings，
// 不经过 NSBundle/NSData 任何 Foundation API，因此在 dlopen 注入路径下
// dyld interpose 无效（RTLD_NEXT 为 NULL），只能改 Mach-O 的符号指针。
//
// 宿主是 musl，交叉编译 Darwin：全部结构体与函数原型手写，不依赖任何系统头。

typedef unsigned long size_t;
typedef unsigned long long uint64_t;
typedef unsigned int uint32_t;
typedef unsigned short uint16_t;
typedef int int32_t;
typedef unsigned char uint8_t;
typedef long ssize_t;
typedef unsigned long uintptr_t;

typedef void *id;
extern void NSLog(id, ...);

extern void *malloc(size_t);
extern void free(void *);
extern size_t strlen(const char *);
extern int strcmp(const char *, const char *);
extern int strncmp(const char *, const char *, size_t);
extern char *strstr(const char *, const char *);
extern void *memcpy(void *, const void *, size_t);
extern char *getenv(const char *);
extern int snprintf(char *, size_t, const char *, ...);

// ---------- libc I/O（不 hook，用来写中文词表落盘副本） ----------
typedef struct _FILE FILE;
extern FILE *fopen(const char *, const char *);
extern size_t fwrite(const void *, size_t, size_t, FILE *);
extern int fclose(FILE *);
extern int open(const char *, int, ...);
extern int openat(int, const char *, int, ...);

// ---------- Mach-O ----------
#define MH_MAGIC_64 0xfeedfacf

struct mach_header_64 {
    uint32_t magic;
    int32_t  cputype;
    int32_t  cpusubtype;
    uint32_t filetype;
    uint32_t ncmds;
    uint32_t sizeofcmds;
    uint32_t flags;
    uint32_t reserved;
};

struct load_command {
    uint32_t cmd;
    uint32_t cmdsize;
};

struct segment_command_64 {
    uint32_t cmd;
    uint32_t cmdsize;
    char     segname[16];
    uint64_t vmaddr;
    uint64_t vmsize;
    uint64_t fileoff;
    uint64_t filesize;
    int32_t  maxprot;
    int32_t  initprot;
    uint32_t nsects;
    uint32_t flags;
};

struct section_64 {
    char     sectname[16];
    char     segname[16];
    uint64_t addr;
    uint64_t size;
    uint32_t offset;
    uint32_t align;
    uint32_t reloff;
    uint32_t nreloc;
    uint32_t flags;
    uint32_t reserved1;
    uint32_t reserved2;
    uint32_t reserved3;
};

struct symtab_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t symoff;
    uint32_t nsyms;
    uint32_t stroff;
    uint32_t strsize;
};

struct dysymtab_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t ilocalsym;
    uint32_t nlocalsym;
    uint32_t iextdefsym;
    uint32_t nextdefsym;
    uint32_t iundefsym;
    uint32_t nundefsym;
    uint32_t tocoff;
    uint32_t ntoc;
    uint32_t modtaboff;
    uint32_t nmodtab;
    uint32_t extrefsymoff;
    uint32_t nextrefsyms;
    uint32_t indirectsymoff;
    uint32_t nindirectsyms;
    uint32_t extreloff;
    uint32_t nextrel;
    uint32_t locreloff;
    uint32_t nlocrel;
};

struct nlist_64 {
    uint32_t n_strx;
    uint8_t  n_type;
    uint8_t  n_sect;
    uint16_t n_desc;
    uint64_t n_value;
};

#define LC_SEGMENT_64   0x19
#define LC_SYMTAB       0x2
#define LC_DYSYMTAB     0xb
#define S_LAZY_SYMBOL_POINTERS  0x7
#define S_NON_LAZY_SYMBOL_POINTERS 0x6

// dyld
typedef struct { const char *dli_fname; void *dli_fbase; } Dl_info;
extern int dladdr(const void *, Dl_info *);

// 自身镜像头：由下面的 ts_own_header() 在运行时取
static const struct mach_header_64 *ts_own_header(void);

// ---------- 自身镜像定位 ----------
static const struct mach_header_64 *ts_own_header(void) {
    Dl_info info;
    if (dladdr((void *)ts_own_header, &info) && info.dli_fbase)
        return (const struct mach_header_64 *)info.dli_fbase;
    return 0;
}

// 把自身 Mach-O 里对 symName 的绑定替换成 replacement
static int ts_rebind(const char *symName, void *replacement) {
    const struct mach_header_64 *hdr = ts_own_header();
    if (!hdr || hdr->magic != MH_MAGIC_64) return 0;

    const uint8_t *base = (const uint8_t *)hdr;
    const struct load_command *lc = (const struct load_command *)(base + sizeof(*hdr));
    const struct symtab_command *symtab = 0;
    const struct dysymtab_command *dysymtab = 0;
    uint64_t textVmaddr = 0;

    uint32_t i;
    for (i = 0; i < hdr->ncmds; i++) {
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            if (seg->segname[0] == '_' && seg->segname[1] == '_' &&
                seg->segname[2] == 'T' && seg->segname[3] == 'E')
                textVmaddr = seg->vmaddr;
        } else if (lc->cmd == LC_SYMTAB) {
            symtab = (const struct symtab_command *)lc;
        } else if (lc->cmd == LC_DYSYMTAB) {
            dysymtab = (const struct dysymtab_command *)lc;
        }
        lc = (const struct load_command *)((const uint8_t *)lc + lc->cmdsize);
    }
    if (!symtab || !dysymtab) return 0;

    // ASLR slide：运行时基址 - 首选 vmaddr
    uintptr_t slide = (uintptr_t)hdr - (uintptr_t)textVmaddr;

    const struct nlist_64 *syms = (const struct nlist_64 *)(uintptr_t)(symtab->symoff + slide);
    const char *strtab = (const char *)(uintptr_t)(symtab->stroff + slide);
    const uint32_t *indirect = (const uint32_t *)(uintptr_t)(dysymtab->indirectsymoff + slide);

    int patched = 0;
    lc = (const struct load_command *)(base + sizeof(*hdr));
    for (i = 0; i < hdr->ncmds; i++) {
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            const struct section_64 *sect = (const struct section_64 *)(seg + 1);
            uint32_t s;
            for (s = 0; s < seg->nsects; s++, sect++) {
                uint32_t type = sect->flags & 0xff;
                // 只改 __la_symbol_ptr（__DATA，可写）。__got 在 __DATA_CONST，
                // iOS 16 上加载后只读，写它必崩。
                if (type != S_LAZY_SYMBOL_POINTERS)
                    continue;
                void **ptrs = (void **)(uintptr_t)(sect->addr + slide);
                uint32_t count = (uint32_t)(sect->size / sizeof(void *));
                uint32_t k;
                for (k = 0; k < count; k++) {
                    uint32_t symIdx = indirect[sect->reserved1 + k];
                    if (symIdx == 0x80000000u || symIdx == 0xFFFFFFFFu) continue;
                    const char *name = strtab + syms[symIdx].n_strx;
                    if (strcmp(name, symName) == 0) {
                        ptrs[k] = replacement;
                        patched++;
                    }
                }
            }
        }
        lc = (const struct load_command *)((const uint8_t *)lc + lc->cmdsize);
    }
    return patched;
}

// ---------- 中文词表落盘 ----------
#include "TableData.h"

static char gZhPath[512];
static int  gZhReady = 0;
static int (*orig_open)(const char *, int, ...) = 0;
static int (*orig_openat)(int, const char *, int, ...) = 0;

static int ts_b64val(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

static void ts_write_table(void) {
    const char *home = getenv("HOME");
    if (!home) return;
    snprintf(gZhPath, sizeof(gZhPath), "%s/Documents/.tszh-open.strings", home);

    size_t n = strlen(kTSZHBase64);
    unsigned char *out = (unsigned char *)malloc(n / 4 * 3 + 4);
    if (!out) return;

    size_t o = 0;
    int acc = 0, bits = 0;
    size_t i;
    for (i = 0; i < n; i++) {
        char c = kTSZHBase64[i];
        if (c == '=') break;
        int v = ts_b64val(c);
        if (v < 0) continue;
        acc = (acc << 6) | v;
        bits += 6;
        if (bits >= 8) { bits -= 8; out[o++] = (unsigned char)((acc >> bits) & 0xff); }
    }

    FILE *f = fopen(gZhPath, "wb");
    if (!f) { free(out); return; }
    size_t wrote = fwrite(out, 1, o, f);
    fclose(f);
    free(out);
    if (wrote == o) gZhReady = 1;
    NSLog(@"[TSZH-open] table %lu bytes -> %s", (unsigned long)o, gZhPath);
}

static int ts_is_target(const char *p) {
    if (!p) return 0;
    return strstr(p, "/Base.lproj/Localizable.strings") != 0;
}

static int ts_open(const char *path, int flags, ...) {
    if (gZhReady && ts_is_target(path)) {
        int fd = orig_open ? orig_open(gZhPath, flags) : open(gZhPath, flags);
        if (fd >= 0) {
            NSLog(@"[TSZH-open] redirected %s", path);
            return fd;
        }
    }
    return orig_open ? orig_open(path, flags) : open(path, flags);
}

static int ts_openat(int dirfd, const char *path, int flags, ...) {
    if (gZhReady && ts_is_target(path)) {
        int fd = orig_open ? orig_open(gZhPath, flags) : open(gZhPath, flags);
        if (fd >= 0) {
            NSLog(@"[TSZH-open] redirected (openat) %s", path);
            return fd;
        }
    }
    return orig_openat ? orig_openat(dirfd, path, flags) : openat(dirfd, path, flags);
}

__attribute__((constructor)) static void tszh_open_init(void) {
    ts_write_table();
    if (!gZhReady) { NSLog(@"[TSZH-open] table not ready, skip"); return; }

    // 先取原始实现，再换指针，避免自身调用被劫持
    orig_open   = (int (*)(const char *, int, ...))0;
    orig_openat = (int (*)(int, const char *, int, ...))0;

    // 用 dlsym 拿原函数作为兜底实现
    extern void *dlsym(void *, const char *);
    void *realOpen   = dlsym((void *)-2, "open");    // RTLD_DEFAULT
    void *realOpenat = dlsym((void *)-2, "openat");
    orig_open   = (int (*)(const char *, int, ...))realOpen;
    orig_openat = (int (*)(int, const char *, int, ...))realOpenat;

    int a = ts_rebind("_open", (void *)ts_open);
    int b = ts_rebind("_openat", (void *)ts_openat);
    NSLog(@"[TSZH-open] rebound open=%d openat=%d", a, b);
}
