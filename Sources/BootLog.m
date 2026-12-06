//
//  BootLog.m
//  WBDuoGlass
//
//  在 dyld 加载阶段（main 之前）就写一条日志，用于区分两种闪退：
//  1) 日志文件完全不存在  → 进程在 exec/签名校验阶段就被系统杀了（AMFI/entitlements 问题）；
//  2) 日志存在且有内容    → 二进制已启动，崩溃发生在代码里。
//  同时记录签名里的 App Group，判断 group 是否真的参与问题。
//

#import <Foundation/Foundation.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <string.h>
#import <dlfcn.h>

static void WBBootAppend(NSString *line) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docs = paths.firstObject;
    if (!docs.length) return;
    [[NSFileManager defaultManager] createDirectoryAtPath:docs
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSString *path = [docs stringByAppendingPathComponent:@"WBDuoGlass-boot.log"];
    NSString *text = [line stringByAppendingString:@"\n"];
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) return;
    const char *bytes = text.UTF8String;
    write(fd, bytes, strlen(bytes));
    close(fd);
}

static NSArray<NSString *> *WBBootEntitledGroups(void) {
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    if (!security) return @[];
    typedef void *(*create_fn)(CFAllocatorRef);
    typedef CFTypeRef (*copy_fn)(void *, CFStringRef, CFErrorRef *);
    create_fn createTask = (create_fn)dlsym(security, "SecTaskCreateFromSelf");
    copy_fn copyValue = (copy_fn)dlsym(security, "SecTaskCopyValueForEntitlement");
    id value = nil;
    if (createTask && copyValue) {
        void *task = createTask(kCFAllocatorDefault);
        if (task) {
            CFTypeRef raw = copyValue(task, (__bridge CFStringRef)@"com.apple.security.application-groups", NULL);
            value = CFBridgingRelease(raw);
            CFRelease(task);
        }
    }
    dlclose(security);
    NSMutableArray<NSString *> *groups = [NSMutableArray array];
    if ([value isKindOfClass:NSString.class]) [groups addObject:value];
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in value) {
            if ([item isKindOfClass:NSString.class]) [groups addObject:item];
        }
    }
    return groups;
}

__attribute__((constructor))
static void WBBootMarker(void) {
    @autoreleasepool {
        WBBootAppend([NSString stringWithFormat:@"boot: dyld constructor · %@",
                      NSDate.date]);
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier ?: @"?";
        NSArray<NSString *> *groups = WBBootEntitledGroups();
        WBBootAppend([NSString stringWithFormat:@"boot: bundle=%@ groups=%@",
                      bundle, groups.count ? [groups componentsJoinedByString:@","] : @"(none)"]);
        for (NSString *group in groups) {
            NSURL *url = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
            WBBootAppend([NSString stringWithFormat:@"boot: group %@ -> %@",
                          group, url.path ?: @"(容器不存在)"]);
        }
    }
}