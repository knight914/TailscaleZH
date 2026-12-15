// TailscaleZH —— Tailscale iOS 简体中文界面汉化
//
// Tailscale 1.102 起界面文案不再走 NSBundle 本地化 API，而是在启动时直接读取
// <App>/Base.lproj/Localizable.strings（key -> 文案）自行查表。
// 因此这里拦截「读取该文件」的各类入口，用内嵌的中文词表替换返回值：
//   NSData / NSDictionary / NSString 的 contentsOfFile/URL 系列
//   NSBundle pathForResource/URLForResource（改指向内嵌中文词表落盘副本）
// 不修改 App 包体、不破坏签名，App 升级后依旧生效。

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "TableData.h"

static NSString *const TSZHFileSuffix = @"/Base.lproj/Localizable.strings";

static NSData *gBlob = nil;
static NSDictionary *gDict = nil;
static NSString *gTmpPath = nil;
static dispatch_once_t gOnce;

static void TSZHPrepare(void) {
    dispatch_once(&gOnce, ^{
        NSData *d = [[NSData alloc] initWithBase64EncodedString:[NSString stringWithUTF8String:kTSZHTableB64]
                                                        options:NSDataBase64DecodingIgnoreUnknownCharacters];
        gBlob = d;
        if (d) {
            id obj = [NSPropertyListSerialization propertyListWithData:d
                                                              options:NSPropertyListImmutable
                                                               format:NULL
                                                                error:NULL];
            if ([obj isKindOfClass:[NSDictionary class]]) gDict = (NSDictionary *)obj;
        }
        if (!gBlob) gBlob = [NSData data];
        if (!gDict) gDict = @{};
        // 落盘一份，供按路径读取的调用方使用
        NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:@"tszh-Localizable.strings"];
        if ([gBlob writeToFile:p atomically:YES]) {
            gTmpPath = p;
        } else {
            gTmpPath = nil;
            NSLog(@"[TSZH] failed to write temp strings to %@", p);
        }
        NSLog(@"[TSZH] loaded %lu entries, tmp=%@", (unsigned long)gDict.count, gTmpPath);
    });
}

static BOOL TSZHIsTargetPath(NSString *path) {
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return NO;
    if (![path hasSuffix:TSZHFileSuffix]) return NO;
    return YES;
}

static BOOL TSZHIsTargetURL(NSURL *url) {
    if (![url isKindOfClass:[NSURL class]]) return NO;
    if (![url isFileURL]) return NO;
    return TSZHIsTargetPath(url.path);
}

// 内容型检查：即便文件名不同（例如 App 自带副本），只要是 key->文案 的同一张表也替换
// 当前未接入调用链，保留备用（-Werror 下需标记 unused，否则 CI 编译失败）
static BOOL __attribute__((unused)) TSZHLooksLikeOurTable(NSDictionary *d) {
    if (![d isKindOfClass:[NSDictionary class]] || d.count < 200) return NO;
    static NSString *probes[] = { @"connected", @"actionCancel", @"advancedDNSSettings" };
    for (int i = 0; i < 3; i++) {
        if (![d objectForKey:probes[i]]) return NO;
    }
    return YES;
}

%hook NSData

+ (instancetype)dataWithContentsOfFile:(NSString *)path {
    if (TSZHIsTargetPath(path)) { TSZHPrepare(); if (gBlob.length) return gBlob; }
    return %orig;
}

+ (instancetype)dataWithContentsOfFile:(NSString *)path options:(NSUInteger)opts error:(NSError **)err {
    if (TSZHIsTargetPath(path)) {
        TSZHPrepare();
        if (gBlob.length) { if (err) *err = nil; return gBlob; }
    }
    return %orig;
}

+ (instancetype)dataWithContentsOfURL:(NSURL *)url {
    if (TSZHIsTargetURL(url)) { TSZHPrepare(); if (gBlob.length) return gBlob; }
    return %orig;
}

+ (instancetype)dataWithContentsOfURL:(NSURL *)url options:(NSUInteger)opts error:(NSError **)err {
    if (TSZHIsTargetURL(url)) {
        TSZHPrepare();
        if (gBlob.length) { if (err) *err = nil; return gBlob; }
    }
    return %orig;
}

%end

%hook NSDictionary

+ (instancetype)dictionaryWithContentsOfFile:(NSString *)path {
    if (TSZHIsTargetPath(path)) { TSZHPrepare(); if (gDict.count) return gDict; }
    return %orig;
}

+ (instancetype)dictionaryWithContentsOfURL:(NSURL *)url {
    if (TSZHIsTargetURL(url)) { TSZHPrepare(); if (gDict.count) return gDict; }
    return %orig;
}

%end

%hook NSString

+ (instancetype)stringWithContentsOfFile:(NSString *)path encoding:(NSUInteger)enc error:(NSError **)err {
    if (TSZHIsTargetPath(path)) {
        TSZHPrepare();
        if (gBlob.length) {
            NSString *s = [[NSString alloc] initWithData:gBlob encoding:enc];
            if (s) { if (err) *err = nil; return s; }
        }
    }
    return %orig;
}

%end

// 走 bundle 资源查找的路径：改指向落盘的中文词表
%hook NSBundle

- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    if (gTmpPath && [name isEqualToString:@"Localizable"] && [ext isEqualToString:@"strings"]) {
        NSString *p = %orig;
        if (p || self.bundlePath.length) return gTmpPath;
    }
    return %orig;
}

- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext {
    if (gTmpPath && [name isEqualToString:@"Localizable"] && [ext isEqualToString:@"strings"]) {
        return [NSURL fileURLWithPath:gTmpPath];
    }
    return %orig;
}

- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    NSString *orig = %orig;
    TSZHPrepare();
    if (gDict.count && [orig isKindOfClass:[NSString class]]) {
        NSString *zh = gDict[orig];
        if (zh) return zh;
    }
    return orig;
}

%end

%ctor {
    TSZHPrepare();
}