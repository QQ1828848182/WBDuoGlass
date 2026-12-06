//
//  WBSandbox.m
//  微博版沙盒逃逸与容器定位，结构移植自 PIE-xu/WCDuoGlass（GPL-3.0）。
//

#import "WBSandbox.h"
#import "worse_query.h"

#include <dlfcn.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/fsgetpath.h>
#include <sys/sysctl.h>
#include <dirent.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <objc/message.h>
#include <objc/runtime.h>

// Linux 的 Theos SDK 不带 xpc 头；iOS SDK 有，直接用它。
#if __has_include(<xpc/xpc.h>)
#include <xpc/xpc.h>
#else
typedef void *xpc_object_t;
extern xpc_object_t xpc_string_create(const char *string);
#endif

static NSString *const kDefaultGroup = @"group.com.example.wbduoglass";
static NSString *const kOverrideKey = @"wbduoglass.appGroupOverride";

#pragma mark - Entitlements

static id WBCopyEntitlement(NSString *key) {
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    if (!security) return nil;
    typedef void *(*create_fn)(CFAllocatorRef);
    typedef CFTypeRef (*copy_fn)(void *, CFStringRef, CFErrorRef *);
    create_fn createTask = (create_fn)dlsym(security, "SecTaskCreateFromSelf");
    copy_fn copyValue = (copy_fn)dlsym(security, "SecTaskCopyValueForEntitlement");
    id value = nil;
    if (createTask && copyValue) {
        void *task = createTask(kCFAllocatorDefault);
        if (task) {
            CFTypeRef raw = copyValue(task, (__bridge CFStringRef)key, NULL);
            value = CFBridgingRelease(raw);
            CFRelease(task);
        }
    }
    dlclose(security);
    return value;
}

NSArray<NSString *> *WBEntitledAppGroups(void) {
    id value = WBCopyEntitlement(@"com.apple.security.application-groups");
    NSMutableArray<NSString *> *groups = [NSMutableArray array];
    if ([value isKindOfClass:NSString.class]) [groups addObject:value];
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in value) {
            if ([item isKindOfClass:NSString.class]) [groups addObject:item];
        }
    }
    return groups;
}

NSString *WBAppGroupOverride(void) {
    NSString *value = [NSUserDefaults.standardUserDefaults stringForKey:kOverrideKey];
    value = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return value.length ? value : nil;
}

void WBSetAppGroupOverride(NSString *_Nullable group) {
    NSString *value = [group stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (value.length) {
        [NSUserDefaults.standardUserDefaults setObject:value forKey:kOverrideKey];
    } else {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kOverrideKey];
    }
}

NSString *WBResolvedAppGroup(void) {
    NSMutableArray<NSString *> *ordered = [NSMutableArray array];
    NSString *override = WBAppGroupOverride();
    if (override) [ordered addObject:override];

    NSArray<NSString *> *entitled = WBEntitledAppGroups();
    for (NSString *g in entitled) {
        if ([g rangeOfString:@"wbduoglass" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [ordered addObject:g];
        }
    }
    for (NSString *g in entitled) {
        if (![ordered containsObject:g]) [ordered addObject:g];
    }
    if (![ordered containsObject:kDefaultGroup]) [ordered addObject:kDefaultGroup];

    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *g in ordered) {
        if ([files containerURLForSecurityApplicationGroupIdentifier:g]) return g;
    }
    return nil;
}

#pragma mark - Grant

static NSString *WBDescribe(int64_t code) {
    switch (code) {
        case -1: return @"consume failed";
        case -2: return @"API missing";
        case -3: return @"query create failed";
        case -4: return @"symlink failed";
        case -5: return @"query rejected";
        case -6: return @"no token";
        case -8: return @"token does not open target";
        case -255: return @"target missing";
        default: return [NSString stringWithFormat:@"%lld", code];
    }
}

int64_t WBGrantAccess(NSString *path, NSString **method) {
    NSString *group = WBResolvedAppGroup();
    if (!group) {
        if (method) *method = @"no-app-group";
        return -1;
    }
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0 && errno == ENOENT) {
        if (method) *method = WBDescribe(-255);
        return -1;
    }

    NSMutableArray<NSString *> *attempts = [NSMutableArray array];
    for (int pass = 0; pass < 2; ++pass) {
        BOOL alt = (pass == 1);
        int64_t handle = worse_query(path, group, alt, false);
        if (handle >= 0) {
            int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
            if (fd >= 0) {
                close(fd);
                if (method) *method = alt ? @"alt flags" : @"std flags";
                return handle;
            }
            if (errno == EPERM) {
                worse_query_release(handle);
                handle = -8;
            } else {
                if (method) *method = alt ? @"alt flags" : @"std flags";
                return handle;
            }
        }
        [attempts addObject:[NSString stringWithFormat:@"%@: %@", alt ? @"alt" : @"std", WBDescribe(handle)]];
        if (handle == -2) break;
    }
    if (method) *method = [attempts componentsJoinedByString:@"; "];
    return -1;
}

void WBReleaseAccess(int64_t handle) {
    worse_query_release(handle);
}

#pragma mark - 微博容器定位

typedef void *(*q_create_fn)(void);
typedef void (*q_set_class_fn)(void *, uint64_t);
typedef void (*q_set_identifiers_fn)(void *, xpc_object_t);
typedef void (*q_set_flags_fn)(void *, uint64_t);
typedef void *(*q_get_one_fn)(void *);
typedef const char *(*q_obj_path_fn)(void *);
typedef void (*q_free_fn)(void *);

/// 用 fsgetpath 做 inode 反查：微博的偏好文件路径里带 com.sina.weibo。
static NSString *WBInodeScanWeiboContainer(NSMutableString *log) {
    struct statfs volume;
    if (statfs(NSHomeDirectory().fileSystemRepresentation, &volume) != 0) {
        [log appendString:@"inode 扫描：statfs 失败\n"];
        return nil;
    }
    uint64_t top = 0;
    NSString *probe = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    int fd = open(probe.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600);
    if (fd >= 0) {
        struct stat st;
        if (fstat(fd, &st) == 0) top = st.st_ino;
        close(fd);
        unlink(probe.fileSystemRepresentation);
    }
    const uint64_t margin = 262144, fallbackTop = 40000000;
    uint64_t start = top ? top + margin : fallbackTop;

    char path[PATH_MAX];
    NSTimeInterval began = NSProcessInfo.processInfo.systemUptime;
    uint64_t scanned = 0, hits = 0;
    NSString *found = nil;

    for (uint64_t inode = start; inode >= 16; --inode) {
        if ((inode & 4095) == 0 && NSProcessInfo.processInfo.systemUptime - began > 25.0) break;
        scanned++;
        if (fsgetpath(path, sizeof(path), &volume.f_fsid, inode) <= 0) continue;
        if (!strstr(path, "Containers/Data/Application/")) continue;
        if (!strstr(path, "com.sina.weibo")) continue;
        hits++;
        NSString *full = [NSString stringWithUTF8String:path];
        if (!full.length) continue;
        if ([full hasPrefix:@"/var/"]) full = [@"/private" stringByAppendingString:full];
        NSArray<NSString *> *parts = [full componentsSeparatedByString:@"/"];
        NSUInteger idx = [parts indexOfObject:@"Application"];
        if (idx == NSNotFound || idx + 1 >= parts.count) continue;
        NSString *uuid = parts[idx + 1];
        if (![[NSUUID alloc] initWithUUIDString:uuid]) continue;
        NSString *container = [@"/private/var/mobile/Containers/Data/Application"
                               stringByAppendingPathComponent:uuid];
        [log appendFormat:@"inode %llu → %@\n  容器：%@\n", inode, full, container];
        found = container;
        break;
    }
    [log appendFormat:@"inode 扫描：从 %llu 向下扫 %llu 个 inode，命中微博路径 %llu 个，用时 %.2fs%@\n",
     start, scanned, hits, NSProcessInfo.processInfo.systemUptime - began,
     found ? @"" : @"（未找到）"];
    return found;
}

NSString *WBWeiboDataContainer(NSString **diagnostic) {
    NSMutableString *log = [NSMutableString string];
    dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY | RTLD_LOCAL);
    Class proxy = NSClassFromString(@"LSApplicationProxy");
    SEL proxySel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (proxy && [proxy respondsToSelector:proxySel]) {
        id appProxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxy, proxySel, @"com.sina.weibo");
        if (appProxy) {
            for (NSString *key in @[@"dataContainerURL", @"containerURL", @"bundleURL"]) {
                SEL getter = NSSelectorFromString(key);
                if (![appProxy respondsToSelector:getter]) {
                    [log appendFormat:@"LSApplicationProxy 无 %@ 属性\n", key];
                    continue;
                }
                id value = ((id (*)(id, SEL))objc_msgSend)(appProxy, getter);
                NSString *path = [value isKindOfClass:NSURL.class] ? ((NSURL *)value).path : nil;
                [log appendFormat:@"LSApplicationProxy.%@ = %@\n", key, path ?: @"(nil)"];
                if (path.length && [path hasPrefix:@"/private/var/mobile/Containers/Data/Application/"]) {
                    if (diagnostic) *diagnostic = log;
                    return path;
                }
            }
        } else {
            [log appendString:@"LSApplicationProxy 返回 nil —— 微博可能没有安装\n"];
        }
    } else {
        [log appendString:@"LSApplicationProxy 不可用\n"];
    }

    void *mgr = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!mgr) {
        [log appendString:@"dlopen libsystem_containermanager 失败\n"];
        if (diagnostic) *diagnostic = log;
        return nil;
    }
    q_create_fn create = (q_create_fn)dlsym(mgr, "container_query_create");
    q_set_class_fn setClass = (q_set_class_fn)dlsym(mgr, "container_query_set_class");
    q_set_identifiers_fn setIdentifiers = (q_set_identifiers_fn)dlsym(mgr, "container_query_set_identifiers");
    q_set_flags_fn setFlags = (q_set_flags_fn)dlsym(mgr, "container_query_operation_set_flags");
    q_get_one_fn getOne = (q_get_one_fn)dlsym(mgr, "container_query_get_single_result");
    q_obj_path_fn getPath = (q_obj_path_fn)dlsym(mgr, "container_object_get_path");
    q_free_fn freeQuery = (q_free_fn)dlsym(mgr, "container_query_free");
    if (!create || !setClass || !setIdentifiers || !setFlags || !getOne || !getPath || !freeQuery) {
        dlclose(mgr);
        [log appendString:@"container_query 符号缺失\n"];
        if (diagnostic) *diagnostic = log;
        return nil;
    }

    NSString *found = nil;
    for (uint64_t cls = 0; cls <= 32 && !found; ++cls) {
        void *q = create();
        if (!q) continue;
        setClass(q, cls);
        setIdentifiers(q, xpc_string_create("com.sina.weibo"));
        setFlags(q, 0x100000000ULL);
        void *obj = getOne(q);
        const char *raw = obj ? getPath(obj) : NULL;
        NSString *path = raw ? [NSString stringWithUTF8String:raw] : nil;
        freeQuery(q);
        if (!path.length) continue;
        if ([path hasPrefix:@"/var/"]) path = [@"/private" stringByAppendingString:path];
        [log appendFormat:@"container_query class %llu → %@\n", cls, path];
        if ([path hasPrefix:@"/private/var/mobile/Containers/Data/Application/"] ||
            [path hasPrefix:@"/private/var/containers/Data/Application/"]) {
            found = path;
        }
    }
    dlclose(mgr);
    if (!found) [log appendString:@"container_query 未命中，改用 inode 反查\n"];
    if (diagnostic) *diagnostic = log;
    if (found) return found;

    NSString *scanned = WBInodeScanWeiboContainer(log);
    if (diagnostic) *diagnostic = log;
    return scanned;
}

#pragma mark - Library/Preferences 定位

static NSString *WBContainerIdentity(NSString *container) {
    NSString *meta = [container stringByAppendingPathComponent:
                      @".com.apple.mobile_container_manager.metadata.plist"];
    int fd = open(meta.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return [NSString stringWithFormat:@"(metadata errno=%d %s)", errno, strerror(errno)];
    uint8_t buffer[65536];
    ssize_t got = read(fd, buffer, sizeof(buffer));
    close(fd);
    if (got <= 0) return @"(metadata 读不到)";
    NSData *data = [NSData dataWithBytes:buffer length:(NSUInteger)got];
    NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:data
                                                                   options:NSPropertyListImmutable
                                                                    format:NULL
                                                                     error:nil];
    NSString *identifier = [plist isKindOfClass:NSDictionary.class] ? plist[@"MCMMetadataIdentifier"] : nil;
    return identifier.length ? identifier : @"(无标识)";
}

NSArray<NSString *> *WBPreferencesDirectories(NSString **diagnostic) {
    NSMutableString *log = [NSMutableString string];
    if (!WBResolvedAppGroup()) {
        [log appendString:@"没有可用的 App Group：本 App 的签名里没有 application-groups，或 Group 容器不存在。\n"
                          @"沙盒逃逸需要至少一个可用的 App Group，请用含 App Groups 的证书重签，或使用 TrollStore。\n"];
        if (diagnostic) *diagnostic = log;
        return @[];
    }
    NSString *container = WBWeiboDataContainer(&log);
    if (!container) {
        if (diagnostic) *diagnostic = log;
        return @[];
    }

    NSString *method = nil;
    int64_t token = WBGrantAccess(container, &method);
    [log appendFormat:@"授权容器根 %@\n  → %@\n", container, method ?: @"(nil)"];
    if (token < 0) {
        if (diagnostic) *diagnostic = log;
        return @[];
    }

    NSMutableArray<NSString *> *known = [NSMutableArray array];
    for (NSString *relative in @[@"Library/WeiboCache", @"Library/WBMP",
                                 @"Library/Preferences/com.sina.weibo.plist",
                                 @"Library/Preferences/WBAB2GlobalConfiguration.plist"]) {
        struct stat info;
        NSString *probe = [container stringByAppendingPathComponent:relative];
        if (lstat(probe.fileSystemRepresentation, &info) == 0) [known addObject:relative];
    }
    [log appendFormat:@"微博特征路径：%@\n", known.count ? [known componentsJoinedByString:@", "] : @"（一个都没命中）"];
    [log appendFormat:@"容器身份：%@\n", WBContainerIdentity(container)];

    NSString *prefs = [container stringByAppendingPathComponent:@"Library/Preferences"];
    int fd = open(prefs.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) close(fd);

    NSMutableArray<NSString *> *result = [NSMutableArray array];
    if (fd >= 0) {
        NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:prefs error:nil];
        NSUInteger abCount = 0;
        for (NSString *name in items) {
            if ([name hasSuffix:@"WBAB2Configuration.plist"]) abCount++;
        }
        NSMutableArray<NSString *> *wbNames = [NSMutableArray array];
        for (NSString *name in items) {
            if ([name containsString:@"WBAB"] || [name hasPrefix:@"com.sina.weibo"]) {
                [wbNames addObject:name];
            }
        }
        [log appendFormat:@"Preferences 可进入，共 %lu 个文件，其中 AB 配置 %lu 个\n",
         (unsigned long)items.count, (unsigned long)abCount];
        [log appendFormat:@"相关文件：%@\n", wbNames.count ? [wbNames componentsJoinedByString:@", "] : @"（无）"];
        BOOL hasMain = [[NSFileManager defaultManager] fileExistsAtPath:
                        [prefs stringByAppendingPathComponent:@"com.sina.weibo.plist"]];
        if (abCount > 0 || hasMain) [result addObject:prefs];
    } else {
        [log appendFormat:@"Preferences 打不开 errno=%d (%s)\n", errno, strerror(errno)];
    }

    // 关键：不要释放 token。后续读取/写入 plist 都在这个沙盒扩展覆盖范围内，
    // 一旦 release，fileExists / NSData 读取会全部失败（表现为账号 0、找不到配置文件）。
    // 进程退出后 handle 自动失效，不需要手动清理。
    if (result.count) {
        [log appendString:@"沙盒扩展 token 已保留（进程存活期间有效）\n"];
    } else {
        WBReleaseAccess(token);
    }
    if (diagnostic) *diagnostic = log;
    return result;
}

#pragma mark - 缓存锁定

static NSArray<NSString *> *WBABFileNames(NSString *prefsDir) {
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObject:@"WBAB2GlobalConfiguration.plist"];
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:prefsDir error:nil];
    for (NSString *name in items) {
        if ([name hasSuffix:@"_WBAB2Configuration.plist"]) [names addObject:name];
    }
    return names;
}

BOOL WBSetPrefsLocked(NSString *prefsDir, BOOL locked) {
    if (!prefsDir.length) return NO;
    BOOL ok = YES;
    for (NSString *name in WBABFileNames(prefsDir)) {
        NSString *path = [prefsDir stringByAppendingPathComponent:name];
        struct stat info;
        if (lstat(path.fileSystemRepresentation, &info) != 0) continue;
        u_int32_t flags = locked ? (info.st_flags | UF_IMMUTABLE) : (info.st_flags & ~UF_IMMUTABLE);
        if (flags != info.st_flags && chflags(path.fileSystemRepresentation, flags) != 0) ok = NO;
    }
    return ok;
}

BOOL WBPrefsLocked(NSString *prefsDir) {
    if (!prefsDir.length) return NO;
    NSString *path = [prefsDir stringByAppendingPathComponent:@"WBAB2GlobalConfiguration.plist"];
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) != 0) return NO;
    return (info.st_flags & UF_IMMUTABLE) != 0;
}

BOOL WBProcessIsRunning(NSString *name) {
    if (!name.length) return NO;
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return NO;
    NSMutableData *buffer = [NSMutableData dataWithLength:size];
    if (sysctl(mib, 4, buffer.mutableBytes, &size, NULL, 0) != 0) return NO;
    struct kinfo_proc *procs = (struct kinfo_proc *)buffer.mutableBytes;
    size_t count = size / sizeof(struct kinfo_proc);
    const char *target = name.UTF8String;
    for (size_t i = 0; i < count; i++) {
        const char *comm = procs[i].kp_proc.p_comm;
        if (comm && strcmp(comm, target) == 0) return YES;
    }
    return NO;
}

#pragma mark - 诊断

NSString *WBAppGroupDiagnostics(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"Bundle ID：%@\n", NSBundle.mainBundle.bundleIdentifier ?: @"?"];
    NSArray<NSString *> *groups = WBEntitledAppGroups();
    [out appendFormat:@"签名 App Group（%lu 个）：%@\n", (unsigned long)groups.count,
     groups.count ? [groups componentsJoinedByString:@", "] : @"空"];
    [out appendFormat:@"选用：%@\n", WBResolvedAppGroup() ?: @"无"];

    [out appendString:@"\n── 微博容器探测 ──\n"];
    NSString *containerDiag = nil;
    NSString *container = WBWeiboDataContainer(&containerDiag);
    [out appendString:containerDiag ?: @""];

    if (container) {
        [out appendFormat:@"\n── 授权容器根 ──\n"];
        NSString *method = nil;
        int64_t handle = WBGrantAccess(container, &method);
        [out appendFormat:@"%@ → %@\n", container, handle >= 0 ? @"成功" : (method ?: @"失败")];
        if (handle >= 0) WBReleaseAccess(handle);
    }

    [out appendString:@"\n── Library/Preferences ──\n"];
    NSString *prefsDiag = nil;
    NSArray<NSString *> *prefs = WBPreferencesDirectories(&prefsDiag);
    [out appendString:prefsDiag ?: @""];
    if (prefs.count) [out appendFormat:@"命中：%@\n", prefs.firstObject];

    [out appendFormat:@"\n微博进程：%@\n", WBProcessIsRunning(@"Weibo") ? @"运行中" : @"未运行"];
    return out;
}

#pragma mark - 容器清单（诊断）

static void WBListDir(NSMutableString *out, NSString *dir, NSUInteger limit, NSString *title) {
    [out appendFormat:@"\n── %@ ──\n", title];
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil];
    if (!items.count) { [out appendString:@"(空或打不开)\n"]; return; }
    NSArray *sorted = [items sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger shown = 0;
    for (NSString *name in sorted) {
        if (shown++ >= limit) { [out appendFormat:@"…共 %lu 项\n", (unsigned long)items.count]; break; }
        struct stat st;
        NSString *full = [dir stringByAppendingPathComponent:name];
        lstat(full.fileSystemRepresentation, &st);
        [out appendFormat:@"%@ %@\n", name, S_ISDIR(st.st_mode) ? @"/" : @""];
    }
}

static void WBScanForNames(NSMutableString *out, NSString *dir, int depth,
                           NSUInteger *budget, NSMutableArray<NSString *> *hits) {
    if (depth > 6 || *budget == 0 || hits.count >= 40) return;
    DIR *d = opendir(dir.fileSystemRepresentation);
    if (!d) return;
    struct dirent *entry;
    while ((entry = readdir(d)) != NULL) {
        const char *raw = entry->d_name;
        if (raw[0] == '.' && (raw[1] == '\0' || (raw[1] == '.' && raw[2] == '\0'))) continue;
        if (*budget == 0) break;
        (*budget)--;
        NSString *name = [NSString stringWithUTF8String:raw];
        if (!name.length) continue;
        NSString *full = [dir stringByAppendingPathComponent:name];
        if ([name containsString:@"WBAB2"] || [name isEqualToString:@"com.sina.weibo.plist"]) {
            [hits addObject:full];
        }
        struct stat st;
        BOOL isDir = (entry->d_type == DT_DIR);
        if (entry->d_type == DT_UNKNOWN && lstat(full.fileSystemRepresentation, &st) == 0) {
            isDir = S_ISDIR(st.st_mode);
        }
        if (isDir) WBScanForNames(out, full, depth + 1, budget, hits);
    }
    closedir(d);
}

NSString *WBContainerListing(NSString *container, NSString **_Nullable diagnostic) {
    NSMutableString *out = [NSMutableString string];
    if (!container.length) {
        if (diagnostic) *diagnostic = @"没有容器路径";
        return out;
    }
    int64_t token = WBGrantAccess(container, nil);
    [out appendFormat:@"容器：%@\n授权：%@\n身份：%@\n",
     container, token >= 0 ? @"成功" : @"失败", WBContainerIdentity(container)];
    if (token < 0) {
        if (diagnostic) *diagnostic = out;
        return out;
    }
    WBListDir(out, [container stringByAppendingPathComponent:@"Library"], 60, @"Library");
    WBListDir(out, [container stringByAppendingPathComponent:@"Library/Preferences"], 120, @"Preferences");
    WBListDir(out, [container stringByAppendingPathComponent:@"Documents"], 30, @"Documents");

    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    NSUInteger budget = 120000;
    WBScanForNames(out, container, 0, &budget, hits);
    [out appendString:@"\n── 全容器命中 WBAB2 / com.sina.weibo.plist ──\n"];
    if (hits.count) {
        for (NSString *h in hits) [out appendFormat:@"%@\n", h];
    } else {
        [out appendString:@"(一个都没找到)\n"];
    }
    WBReleaseAccess(token);
    if (diagnostic) *diagnostic = out;
    return out;
}
