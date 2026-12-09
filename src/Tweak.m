// 不依赖任何系统头文件（宿主是 musl，交叉编译到 Darwin 时头文件冲突）
typedef unsigned long size_t;
typedef long ssize_t;
typedef long off_t;
typedef unsigned char uint8_t;
typedef signed char BOOL;
typedef struct _NSZone NSZone;

extern void *memcpy(void *, const void *, size_t);
extern void *memset(void *, int, size_t);
extern size_t strlen(const char *);
extern void *malloc(size_t);
extern int strcmp(const char *, const char *);
extern int snprintf(char *, size_t, const char *, ...);
#define NULL ((void*)0)
extern void free(void *);

// ---------- objc runtime（手写声明，免 SDK） ----------
typedef struct objc_object *id;
typedef struct objc_selector *SEL;
typedef struct objc_class *Class;
typedef struct objc_method *Method;
typedef void (*IMP)(void);
typedef signed char BOOL;
#ifndef YES
#define YES ((BOOL)1)
#define NO  ((BOOL)0)
#endif
#ifndef nil
#define nil ((id)0)
#endif

extern id objc_msgSend(id, SEL, ...);
extern Class objc_getClass(const char *);
extern SEL sel_registerName(const char *);
extern Class object_getClass(id);
extern Method class_getInstanceMethod(Class, SEL);
extern IMP method_setImplementation(Method, IMP);
extern IMP method_getImplementation(Method);
extern BOOL class_addMethod(Class, SEL, IMP, const char *);
extern void NSLog(id, ...);

// ---------- libc ----------
extern void *dlsym(void *, const char *);
#define RTLD_NEXT ((void *)-1L)
#define RTLD_DEFAULT ((void *)-2L)
typedef long ssize_t;
typedef long off_t;
extern void *memcpy(void *, const void *, size_t);
extern void *memset(void *, int, size_t);
extern size_t strlen(const char *);

// ---------- 极简 Foundation 声明 ----------
@interface NSObject
+ (id)alloc;
- (id)init;
- (BOOL)isKindOfClass:(Class)c;
@end

@interface NSString : NSObject
- (const char *)UTF8String;
- (unsigned long)length;
- (BOOL)hasSuffix:(NSString *)s;
- (BOOL)containsString:(NSString *)s;
@end

@interface NSData : NSObject
+ (id)dataWithContentsOfFile:(NSString *)p;
+ (id)dataWithContentsOfFile:(NSString *)p options:(unsigned long)o error:(id *)e;
+ (id)dataWithContentsOfURL:(id)u;
+ (id)dataWithContentsOfURL:(id)u options:(unsigned long)o error:(id *)e;
+ (id)dataWithBytes:(const void *)b length:(unsigned long)l;
- (unsigned long)length;
@end

@interface NSDictionary : NSObject
+ (id)dictionaryWithContentsOfFile:(NSString *)p;
+ (id)dictionaryWithContentsOfURL:(id)u;
@end

@interface NSBundle : NSObject
- (NSString *)pathForResource:(NSString *)n ofType:(NSString *)t;
- (id)URLForResource:(NSString *)n withExtension:(NSString *)t;
- (NSString *)bundlePath;
@end

// ---------- 中文词表 ----------
static int gLogged = 0;
static int gCfHooked = 0;
static unsigned char *gZh = NULL;      // 原始中文 plist
static size_t gZhLen = 0;
static unsigned char *gZhEn = NULL;
static size_t gZhEnLen = 0;
static unsigned char *gZhPad = NULL;   // 补齐到目标长度后的副本（懒得反复构造时用）
static size_t gZhPadLen = 0;

static void ts_ensure_table(void);
#include "TableData.h"   // static const char kTSZHBase64[]

static int ts_b64val(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

static void ts_decode(void) {
    if (gZh) return;
    size_t n = strlen(kTSZHBase64);
    unsigned char *out = (unsigned char *)malloc(n / 4 * 3 + 4);
    size_t o = 0; int buf = 0, bits = 0;
    for (size_t i = 0; i < n; i++) {
        if (kTSZHBase64[i] == '=') break;
        int v = ts_b64val(kTSZHBase64[i]);
        if (v < 0) continue;
        buf = (buf << 6) | v; bits += 6;
        if (bits >= 8) { bits -= 8; out[o++] = (unsigned char)((buf >> bits) & 0xff); }
    }
    gZh = out; gZhLen = o;
    size_t n2 = strlen(kTSZHBase64En);
    unsigned char *out2 = (unsigned char *)malloc(n2 / 4 * 3 + 4);
    size_t o2 = 0; int buf2 = 0, bits2 = 0;
    for (size_t i = 0; i < n2; i++) {
        if (kTSZHBase64En[i] == '=') break;
        int v = ts_b64val(kTSZHBase64En[i]);
        if (v < 0) continue;
        buf2 = (buf2 << 6) | v; bits2 += 6;
        if (bits2 >= 8) { bits2 -= 8; out2[o2++] = (unsigned char)((buf2 >> bits2) & 0xff); }
    }
    gZhEn = out2; gZhEnLen = o2;
    NSLog(@"[TSZH] table decoded: %zu bytes", gZhLen);
}

static void ts_ensure_table(void) {
    static int once = 0;
    if (once) return;
    once = 1;
    ts_decode();
}

// 把二进制 plist 补零到 target 长度（补在 trailer 前 32 字节处，偏移表不变）
static unsigned char *ts_pad_to(size_t target) {
    if (gZhPad && gZhPadLen == target) return gZhPad;
    if (target < gZhLen || gZhLen < 32) return NULL;
    unsigned char *p = (unsigned char *)malloc(target);
    if (!p) return NULL;
    size_t head = gZhLen - 32;
    memcpy(p, gZh, head);
    memset(p + head, 0, target - gZhLen);
    memcpy(p + head + (target - gZhLen), gZh + head, 32);
    if (gZhPad) free(gZhPad);
    gZhPad = p; gZhPadLen = target;
    return p;
}

static BOOL ts_is_target_path(const char *p) {
    if (!p) return NO;
    size_t n = strlen(p);
    const char *suffix = "/Base.lproj/Localizable.strings";
    size_t sn = strlen(suffix);
    if (n < sn) return NO;
    return strcmp(p + (n - sn), suffix) == 0;
}

// ---------- ObjC 层：直接返回中文数据 ----------
static IMP orig_dataFile, orig_dataFileOpt, orig_dataURL, orig_dataURLOpt;
static IMP orig_dictFile, orig_dictURL;

static id ts_nsdata(void) {
    Class c = objc_getClass("NSData");
    SEL s = sel_registerName("dataWithBytes:length:");
    return ((id (*)(id, SEL, const void *, unsigned long))objc_msgSend)((id)c, s, gZh, (unsigned long)gZhLen);
}

static id ts_dataWithContentsOfFile(id self, SEL _cmd, id path) {
    ts_ensure_table();
    const char *p = ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String"));
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSData file hook hit"); return ts_nsdata(); }
    return ((id (*)(id, SEL, id))orig_dataFile)(self, _cmd, path);
}

static id ts_dataWithContentsOfFileOpt(id self, SEL _cmd, id path, unsigned long o, id *e) {
    ts_ensure_table();
    const char *p = ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String"));
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSData file+opt hook hit"); return ts_nsdata(); }
    return ((id (*)(id, SEL, id, unsigned long, id *))orig_dataFileOpt)(self, _cmd, path, o, e);
}

static id ts_dataWithContentsOfURL(id self, SEL _cmd, id url) {
    ts_ensure_table();
    id path = ((id (*)(id, SEL))objc_msgSend)(url, sel_registerName("path"));
    const char *p = path ? ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String")) : NULL;
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSData url hook hit"); return ts_nsdata(); }
    return ((id (*)(id, SEL, id))orig_dataURL)(self, _cmd, url);
}

static id ts_dataWithContentsOfURLOpt(id self, SEL _cmd, id url, unsigned long o, id *e) {
    ts_ensure_table();
    id path = ((id (*)(id, SEL))objc_msgSend)(url, sel_registerName("path"));
    const char *p = path ? ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String")) : NULL;
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSData url+opt hook hit"); return ts_nsdata(); }
    return ((id (*)(id, SEL, id, unsigned long, id *))orig_dataURLOpt)(self, _cmd, url, o, e);
}

static id ts_dictFromData(void) {
    id d = ts_nsdata();
    Class c = objc_getClass("NSPropertyListSerialization");
    SEL s = sel_registerName("propertyListWithData:options:format:error:");
    return ((id (*)(id, SEL, id, unsigned long, void *, id *))objc_msgSend)(
        (id)c, s, d, 0, NULL, NULL);
}

static id ts_dictWithContentsOfFile(id self, SEL _cmd, id path) {
    ts_ensure_table();
    const char *p = ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String"));
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSDictionary file hook hit"); return ts_dictFromData(); }
    return ((id (*)(id, SEL, id))orig_dictFile)(self, _cmd, path);
}

static id ts_dictWithContentsOfURL(id self, SEL _cmd, id url) {
    ts_ensure_table();
    id path = ((id (*)(id, SEL))objc_msgSend)(url, sel_registerName("path"));
    const char *p = path ? ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String")) : NULL;
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSDictionary url hook hit"); return ts_dictFromData(); }
    return ((id (*)(id, SEL, id))orig_dictURL)(self, _cmd, url);
}

// ---------- 实例方法（Swift 的 Data(contentsOf:)/Dictionary(contentsOf:) 会走这里） ----------
static IMP orig_iDataURL, orig_iDataFile, orig_iDictURL, orig_iDictFile;

static id ts_iDataURL(id self, SEL _cmd, id url, unsigned long o, id *e) {
    ts_ensure_table();
    id path = ((id (*)(id, SEL))objc_msgSend)(url, sel_registerName("path"));
    const char *p = path ? ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String")) : NULL;
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSData init url hook hit"); return ts_nsdata(); }
    return ((id (*)(id, SEL, id, unsigned long, id *))orig_iDataURL)(self, _cmd, url, o, e);
}

static id ts_iDataFile(id self, SEL _cmd, id path, unsigned long o, id *e) {
    ts_ensure_table();
    const char *p = ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String"));
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSData init file hook hit"); return ts_nsdata(); }
    return ((id (*)(id, SEL, id, unsigned long, id *))orig_iDataFile)(self, _cmd, path, o, e);
}

static id ts_iDictURL(id self, SEL _cmd, id url) {
    ts_ensure_table();
    id path = ((id (*)(id, SEL))objc_msgSend)(url, sel_registerName("path"));
    const char *p = path ? ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String")) : NULL;
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSDictionary init url hook hit"); return ts_dictFromData(); }
    return ((id (*)(id, SEL, id))orig_iDictURL)(self, _cmd, url);
}

static id ts_iDictFile(id self, SEL _cmd, id path) {
    ts_ensure_table();
    const char *p = ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String"));
    if (ts_is_target_path(p)) { NSLog(@"[TSZH] NSDictionary init file hook hit"); return ts_dictFromData(); }
    return ((id (*)(id, SEL, id))orig_iDictFile)(self, _cmd, path);
}

// ---------- 安装 ----------
static IMP ts_hook_instance_method(const char *cls, const char *sel, IMP repl) {
    Class c = objc_getClass(cls);
    if (!c) return NULL;
    Method m = class_getInstanceMethod(c, sel_registerName(sel));
    if (!m) { NSLog(@"[TSZH] instance %s %s not found", cls, sel); return NULL; }
    return method_setImplementation(m, repl);
}

static IMP ts_hook_class_method(const char *cls, const char *sel, IMP repl) {
    Class c = objc_getClass(cls);
    if (!c) { NSLog(@"[TSZH] class %s not found", cls); return NULL; }
    Class meta = object_getClass((id)c);
    Method m = class_getInstanceMethod(meta, sel_registerName(sel));
    if (!m) { NSLog(@"[TSZH] method %s %s not found", cls, sel); return NULL; }
    return method_setImplementation(m, repl);
}



// ---------- 符号层：dyld interpose（不必 hook App 自己的代码） ----------
extern int open(const char *, int, ...);
extern int openat(int, const char *, int, ...);
extern long read(int, void *, size_t);
extern long pread(int, void *, size_t, long);
extern void *mmap(void *, size_t, int, int, int, long);
extern int close(int);
extern long lseek(int, long, int);
extern long write(int, const void *, size_t);

static int (*r_open)(const char *, int, ...) = 0;
static int (*r_openat)(int, const char *, int, ...) = 0;
static long (*r_read)(int, void *, size_t) = 0;
static long (*r_pread)(int, void *, size_t, long) = 0;
static void *(*r_mmap)(void *, size_t, int, int, int, long) = 0;
static int (*r_close)(int) = 0;
static long (*r_lseek)(int, long, int) = 0;

#define TS_MAXFD 512
static unsigned char gTrack[TS_MAXFD];

// ---------- 调试日志（写沙盒 tmp，便于排查；正式版可关） ----------
extern char *getenv(const char *);
static int ts_log(const char *m) {
#ifndef TSZH_DEBUG
    (void)m; return 0;
#endif
    static char path[512];
    if (!path[0]) {
        const char *home = getenv("HOME");
        if (!home) return 0;
        size_t n = strlen(home);
        if (n + 40 > sizeof(path)) return 0;
        memcpy(path, home, n);
        const char *tail = "/tmp/tszh-debug.log";
        memcpy(path + n, tail, strlen(tail) + 1);
    }
    int fd = open(path, 0x209, 0644);  // O_WRONLY|O_CREAT|O_APPEND
    if (fd < 0) return 0;
    write(fd, m, strlen(m));
    write(fd, "\n", 1);
    close(fd);
    return 1;
}



static void ts_resolve(void) {
    static int once = 0;
    if (once) return; once = 1;
    r_open   = (int (*)(const char *, int, ...))dlsym(RTLD_NEXT, "open");
    r_openat = (int (*)(int, const char *, int, ...))dlsym(RTLD_NEXT, "openat");
    r_read   = (long (*)(int, void *, size_t))dlsym(RTLD_NEXT, "read");
    r_pread  = (long (*)(int, void *, size_t, long))dlsym(RTLD_NEXT, "pread");
    r_mmap   = (void *(*)(void *, size_t, int, int, int, long))dlsym(RTLD_NEXT, "mmap");
    r_close  = (int (*)(int))dlsym(RTLD_NEXT, "close");
    r_lseek  = (long (*)(int, long, int))dlsym(RTLD_NEXT, "lseek");
    NSLog(@"[TSZH] resolve open=%p read=%p mmap=%p", r_open, r_read, r_mmap);
}

static int ts_open(const char *path, int flags, ...) {
    ts_resolve();
    ts_log("call open");
    int fd = r_open(path, flags);
    if (ts_is_target_path(path)) ts_log("open TARGET");
    if (fd >= 0 && fd < TS_MAXFD && ts_is_target_path(path)) { ts_ensure_table(); gTrack[fd] = 1; ts_log("tracked fd"); }
    return fd;
}

static int ts_openat(int dirfd, const char *path, int flags, ...) {
    ts_resolve();
    int fd = r_openat(dirfd, path, flags);
    if (ts_is_target_path(path)) ts_log("openat TARGET");
    if (fd >= 0 && fd < TS_MAXFD && ts_is_target_path(path)) { ts_ensure_table(); gTrack[fd] = 1; ts_log("tracked fd"); }
    return fd;
}

static long ts_read(int fd, void *buf, size_t n) {
    ts_resolve();
    if (fd >= 0 && fd < TS_MAXFD && gTrack[fd] && gZh) {
        long pos = r_lseek(fd, 0, 1);
        if (pos >= 0 && (size_t)pos < gZhLen) {
            size_t left = gZhLen - (size_t)pos;
            size_t c = n < left ? n : left;
            memcpy(buf, gZh + pos, c);
            r_lseek(fd, pos + (long)c, 0);
            ts_log("read served");
            return (long)c;
        }
        if (pos >= (long)gZhLen) return 0;
    }
    return r_read(fd, buf, n);
}

static long ts_pread(int fd, void *buf, size_t n, long off) {
    ts_resolve();
    if (fd >= 0 && fd < TS_MAXFD && gTrack[fd] && gZh && off >= 0 && (size_t)off < gZhLen) {
        size_t left = gZhLen - (size_t)off;
        size_t c = n < left ? n : left;
        memcpy(buf, gZh + off, c);
        return (long)c;
    }
    return r_pread(fd, buf, n, off);
}

static void *ts_mmap(void *addr, size_t len, int prot, int flags, int fd, long off) {
    ts_resolve();
    if (fd >= 0 && fd < TS_MAXFD && gTrack[fd] && gZh && off == 0 && len >= gZhLen) {
        void *m = r_mmap(0, len, 3, 0x1002, -1, 0);
        if (m && m != (void *)-1) {
            unsigned char *p = ts_pad_to(len);
            if (p) { memcpy(m, p, len); ts_log("mmap served"); return m; }
        }
    }
    return r_mmap(addr, len, prot, flags, fd, off);
}

static int ts_close(int fd) {
    ts_resolve();
    if (fd >= 0 && fd < TS_MAXFD) gTrack[fd] = 0;
    return r_close(fd);
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *repl; const void *orig; } ts_interposers[] = {
    { (const void *)ts_open,   (const void *)open },
    { (const void *)ts_openat, (const void *)openat },
    { (const void *)ts_read,   (const void *)read },
    { (const void *)ts_pread,  (const void *)pread },
    { (const void *)ts_mmap,   (const void *)mmap },
    { (const void *)ts_close,  (const void *)close },
};


// ---------- NSBundle 本地化层（Swift/SwiftUI 与 NSLocalizedString 都汇到这里） ----------
static id gDict = 0;

static id ts_dict_cached(void) {
    if (gDict) return gDict;
    ts_ensure_table();
    Class dc = objc_getClass("NSData");
    id d = ((id (*)(id, SEL, const void *, unsigned long))objc_msgSend)(
        (id)dc, sel_registerName("dataWithBytes:length:"), gZh, (unsigned long)gZhLen);
    if (!d) return 0;
    Class pc = objc_getClass("NSPropertyListSerialization");
    id dict = ((id (*)(id, SEL, id, unsigned long, void *, id *))objc_msgSend)(
        (id)pc, sel_registerName("propertyListWithData:options:format:error:"), d, 0, NULL, NULL);
    if (dict) gDict = dict;
    return gDict;
}

static id gDictEn = 0;

static id ts_dict_en_cached(void) {
    if (gDictEn) return gDictEn;
    ts_ensure_table();
    if (!gZhEn || !gZhEnLen) return 0;
    Class dc = objc_getClass("NSData");
    id d = ((id (*)(id, SEL, const void *, unsigned long))objc_msgSend)(
        (id)dc, sel_registerName("dataWithBytes:length:"), gZhEn, (unsigned long)gZhEnLen);
    if (!d) return 0;
    Class pc = objc_getClass("NSPropertyListSerialization");
    id dict = ((id (*)(id, SEL, id, unsigned long, void *, id *))objc_msgSend)(
        (id)pc, sel_registerName("propertyListWithData:options:format:error:"), d, 0, NULL, NULL);
    if (dict) gDictEn = dict;
    return gDictEn;
}

static BOOL ts_is_string(id v) {
    Class sc = objc_getClass("NSString");
    return v && ((BOOL (*)(id, SEL, Class))objc_msgSend)(v, sel_registerName("isKindOfClass:"), sc);
}

static id ts_lookup(id dict, id key) {
    if (!dict || !key) return 0;
    return ((id (*)(id, SEL, id))objc_msgSend)(dict, sel_registerName("objectForKey:"), key);
}

// 先按 key 查（key -> 中文），再按英文原文查（英文 -> 中文）
static id ts_translate(id text) {
    if (!ts_is_string(text)) return 0;
    id v = ts_lookup(ts_dict_cached(), text);
    if (v) return v;
    return ts_lookup(ts_dict_en_cached(), text);
}

static IMP orig_loc3, orig_loc4;

static id ts_loc3(id self, SEL _cmd, id key, id value, id table) {
    if (!gLogged && ts_log(gCfHooked ? "cf:Hooked" : "cf:NOT")) gLogged = 1;
    id r = ((id (*)(id, SEL, id, id, id))orig_loc3)(self, _cmd, key, value, table);
    id t = ts_translate(r);
    if (!t) t = ts_translate(key);
    if (!t) t = ts_translate(value);
    if (t) { ts_log("loc3 hit"); return t; }
    return r;
}

static id ts_loc4(id self, SEL _cmd, id key, id value, id table, id locs) {
    id r = ((id (*)(id, SEL, id, id, id, id))orig_loc4)(self, _cmd, key, value, table, locs);
    id t = ts_translate(r);
    if (!t) t = ts_translate(key);
    if (t) { ts_log("loc4 hit"); return t; }
    return r;
}


// NSBundle 是类簇，真实类可能重写了 localizedStringForKey:，这里把所有子类都挂上
extern int objc_getClassList(Class *buffer, int bufferCount);
extern Class class_getSuperclass(Class cls);

static void ts_hook_bundle_subclasses(void) {
    int n = objc_getClassList(NULL, 0);
    if (n <= 0) return;
    Class *list = (Class *)malloc(sizeof(Class) * (size_t)n);
    if (!list) return;
    n = objc_getClassList(list, n);
    Class nb = objc_getClass("NSBundle");
    int hooked = 0;
    for (int i = 0; i < n; i++) {
        Class c = list[i];
        Class p = c;
        BOOL isBundle = NO;
        while (p) { if (p == nb) { isBundle = YES; break; } p = class_getSuperclass(p); }
        if (!isBundle || c == nb) continue;
        Method m = class_getInstanceMethod(c, sel_registerName("localizedStringForKey:value:table:"));
        if (!m) continue;
        IMP cur = method_getImplementation(m);
        if (cur == (IMP)ts_loc3) continue;
        // 子类自己实现了才挂（继承自 NSBundle 的已经挂过）
        Method own = class_getInstanceMethod(c, sel_registerName("localizedStringForKey:value:table:"));
        if (!own) continue;
        if (cur != orig_loc3) {
            method_setImplementation(m, (IMP)ts_loc3);
            hooked++;
        }
    }
    free(list);
    ts_log("bundle subclasses hooked");
    NSLog(@"[TSZH] hooked bundle subclasses: %d", hooked);
}


// ---------- CoreFoundation 层：CFBundleCopyLocalizedString ----------
typedef const void *CFStringRef;
typedef const void *CFBundleRef;
extern const void *CFRetain(const void *);
extern void CFRelease(const void *);
typedef void (*MSHookFunction_t)(void *, void *, void **);

static CFStringRef (*orig_cfloc)(CFBundleRef, CFStringRef, CFStringRef, CFStringRef) = 0;

static CFStringRef ts_cfloc(CFBundleRef b, CFStringRef key, CFStringRef value, CFStringRef table) {
    CFStringRef r = orig_cfloc ? orig_cfloc(b, key, value, table) : 0;
    id zh = r ? ts_translate((__bridge id)r) : 0;
    if (!zh) zh = ts_translate((__bridge id)key);
    if (zh) { ts_log("cfloc hit"); return (CFStringRef)CFRetain((__bridge const void *)zh); }
    return r;
}

static void ts_hook_cf(void) {
    void *sym = dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (!sym) { NSLog(@"[TSZH] MSHookFunction missing"); return; }
    void *target = dlsym(RTLD_DEFAULT, "CFBundleCopyLocalizedString");
    if (!target) { NSLog(@"[TSZH] CFBundleCopyLocalizedString missing"); return; }
    ((MSHookFunction_t)sym)(target, (void *)ts_cfloc, (void **)&orig_cfloc);
    gCfHooked = 1;
    NSLog(@"[TSZH] cfloc hooked");
}


// ---------- 解析层：CFPropertyListCreateWithData ----------
typedef const void *CFDataRef;
typedef const void *CFDictionaryRef;
typedef const void *CFTypeRef;
typedef const void *CFStringRefT;
extern CFTypeRef CFPropertyListCreateWithData(void *, CFDataRef, unsigned long, void *, void *);
extern CFDataRef CFDataCreate(void *, const unsigned char *, long);
extern int CFDictionaryContainsKey(CFDictionaryRef, const void *);
extern unsigned long CFGetTypeID(const void *);
extern unsigned long CFDictionaryGetTypeID(void);
extern const void *CFStringCreateWithCString(void *, const char *, unsigned int);
extern void CFRelease(const void *);

static CFTypeRef (*orig_plist)(void *, CFDataRef, unsigned long, void *, void *) = 0;
static int gInPlist = 0;

static int ts_is_table_dict(CFDictionaryRef d) {
    if (!d) return 0;
    const char *probes[] = { "connected", "exitNode", "actionCancel" };
    for (int i = 0; i < 3; i++) {
        CFStringRefT k = CFStringCreateWithCString(NULL, probes[i], 0x08000100 /*kCFStringEncodingUTF8*/);
        if (!k) continue;
        int has = CFDictionaryContainsKey(d, k);
        CFRelease(k);
        if (!has) return 0;
    }
    return 1;
}

static CFTypeRef ts_plist(void *alloc, CFDataRef data, unsigned long opt, void *fmt, void *err) {
    CFTypeRef r = orig_plist(alloc, data, opt, fmt, err);
    if (gInPlist || !r || !gZh || !gZhLen) return r;
    if (!r || CFGetTypeID(r) != CFDictionaryGetTypeID()) return r;
    if (!ts_is_table_dict((CFDictionaryRef)r)) return r;
    gInPlist = 1;
    CFDataRef ours = CFDataCreate(NULL, gZh, (long)gZhLen);
    CFTypeRef zh = ours ? orig_plist(alloc, ours, opt, fmt, NULL) : NULL;
    if (ours) CFRelease(ours);
    gInPlist = 0;
    if (zh) { ts_log("plist swapped"); CFRelease(r); return zh; }
    return r;
}

static void ts_hook_plist(void) {
    void *sym = dlsym(RTLD_DEFAULT, "MSHookFunction");
    void *target = dlsym(RTLD_DEFAULT, "CFPropertyListCreateWithData");
    if (!sym || !target) { NSLog(@"[TSZH] plist hook unavailable"); return; }
    ((MSHookFunction_t)sym)(target, (void *)ts_plist, (void **)&orig_plist);
    NSLog(@"[TSZH] plist hook installed");
}


__attribute__((constructor)) static void tszh_init(void) {
    @autoreleasepool {
        ts_resolve();
        ts_log("=== ctor start ===");
        ts_ensure_table();
        orig_dataFile    = ts_hook_class_method("NSData", "dataWithContentsOfFile:", (IMP)ts_dataWithContentsOfFile);
        orig_dataFileOpt = ts_hook_class_method("NSData", "dataWithContentsOfFile:options:error:", (IMP)ts_dataWithContentsOfFileOpt);
        orig_dataURL     = ts_hook_class_method("NSData", "dataWithContentsOfURL:", (IMP)ts_dataWithContentsOfURL);
        orig_dataURLOpt  = ts_hook_class_method("NSData", "dataWithContentsOfURL:options:error:", (IMP)ts_dataWithContentsOfURLOpt);
        orig_dictFile    = ts_hook_class_method("NSDictionary", "dictionaryWithContentsOfFile:", (IMP)ts_dictWithContentsOfFile);
        orig_dictURL     = ts_hook_class_method("NSDictionary", "dictionaryWithContentsOfURL:", (IMP)ts_dictWithContentsOfURL);

        orig_iDataURL  = ts_hook_instance_method("NSData", "initWithContentsOfURL:options:error:", (IMP)ts_iDataURL);
        orig_iDataFile = ts_hook_instance_method("NSData", "initWithContentsOfFile:options:error:", (IMP)ts_iDataFile);
        orig_iDictURL  = ts_hook_instance_method("NSDictionary", "initWithContentsOfURL:", (IMP)ts_iDictURL);
        orig_iDictFile = ts_hook_instance_method("NSDictionary", "initWithContentsOfFile:", (IMP)ts_iDictFile);

        orig_loc3 = ts_hook_instance_method("NSBundle", "localizedStringForKey:value:table:", (IMP)ts_loc3);
        orig_loc4 = ts_hook_instance_method("NSBundle", "localizedStringForKey:value:table:localizations:", (IMP)ts_loc4);
        ts_hook_cf();
        ts_hook_plist();
        ts_hook_bundle_subclasses();
        ts_log("hooks installed");
    }
}
