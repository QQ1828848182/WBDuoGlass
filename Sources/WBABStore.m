// SPDX-License-Identifier: GPL-3.0-only
//
//  WBABStore.m
//  微博 AB 实验配置（WBAB2 / Alchemy）读写引擎。
//

#import "WBABStore.h"
#import "WBSandbox.h"

#include <sys/stat.h>
#include <unistd.h>

static NSString *const kABDictKey = @"WBAB2ServerABDictionaryConfiguration";
static NSString *const kAlchemyPrefix = @"com.mobileconfig.alchemy.session-user-";

#pragma mark - 通用 plist 读写

static NSMutableDictionary *WBReadPlist(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:nil];
    if (!data.length) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListMutableContainersAndLeaves
                                                          format:NULL
                                                           error:nil];
    return [plist isKindOfClass:NSMutableDictionary.class] ? plist : nil;
}

static BOOL WBWritePlist(NSDictionary *plist, NSString *path, NSError **error) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:error];
    if (!data) return NO;
    // 先解锁再写；写完恢复 0600，避免写盘时被别的进程干扰。
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) == 0 && (st.st_flags & UF_IMMUTABLE)) {
        chflags(path.fileSystemRepresentation, st.st_flags & ~UF_IMMUTABLE);
    }
    if (![data writeToFile:path atomically:YES]) {
        if (error) *error = [NSError errorWithDomain:@"WBDuoGlass" code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"写入失败"}];
        return NO;
    }
    chmod(path.fileSystemRepresentation, 0600);
    return YES;
}

#pragma mark - 结果

@implementation WBWriteResult
+ (instancetype)ok:(NSString *)message paths:(NSArray<NSString *> *)paths {
    WBWriteResult *r = [WBWriteResult new];
    r.ok = YES; r.message = message; r.changedPaths = paths;
    return r;
}
+ (instancetype)fail:(NSString *)message {
    WBWriteResult *r = [WBWriteResult new];
    r.ok = NO; r.message = message; r.changedPaths = @[];
    return r;
}
@end

@implementation WBABFile
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ (%@)", self.name, self.uid];
}
@end

#pragma mark - 引擎

@implementation WBABStore

+ (NSArray<NSString *> *)accountsInPreferences:(NSString *)prefsDir {
    NSMutableOrderedSet<NSString *> *uids = [NSMutableOrderedSet orderedSet];
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:prefsDir error:nil];
    // 1) 文件名里的 uid：任意 *WBAB2Configuration.plist（Global 除外），不限定下划线。
    for (NSString *name in items) {
        if (![name hasSuffix:@"WBAB2Configuration.plist"]) continue;
        if ([name isEqualToString:@"WBAB2GlobalConfiguration.plist"]) continue;
        NSString *base = [name stringByDeletingPathExtension];
        NSRange r = [base rangeOfString:@"WBAB2Configuration" options:NSBackwardsSearch];
        if (r.location == NSNotFound) continue;
        NSString *prefix = [base substringToIndex:r.location];
        prefix = [prefix stringByTrimmingCharactersInSet:
                  [NSCharacterSet characterSetWithCharactersInString:@"_- "]];
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(\\d{5,12})$"
                                                                            options:0 error:nil];
        NSTextCheckingResult *m = [re firstMatchInString:prefix options:0
                                                   range:NSMakeRange(0, prefix.length)];
        if (m) [uids addObject:[prefix substringWithRange:m.range]];
        else if (prefix.length) [uids addObject:prefix];
    }
    // 2) Alchemy 会话里的 uid：com.mobileconfig.alchemy.session-user-<uid>。
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSDictionary *main = WBReadPlist(mainPath);
    for (NSString *k in main) {
        if ([k hasPrefix:kAlchemyPrefix] && k.length > kAlchemyPrefix.length) {
            [uids addObject:[k substringFromIndex:kAlchemyPrefix.length]];
        }
    }
    return uids.array;
}

+ (NSArray<WBABFile *> *)abFilesInPreferences:(NSString *)prefsDir {
    if (!prefsDir.length) return @[];
    NSMutableArray<WBABFile *> *files = [NSMutableArray array];
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:prefsDir error:nil];
    for (NSString *name in items) {
        BOOL isGlobal = [name isEqualToString:@"WBAB2GlobalConfiguration.plist"];
        if (!isGlobal && ![name hasSuffix:@"WBAB2Configuration.plist"]) continue;
        WBABFile *f = [WBABFile new];
        f.path = [prefsDir stringByAppendingPathComponent:name];
        f.name = name;
        if (isGlobal) {
            f.uid = @"Global";
        } else {
            NSString *base = [name stringByDeletingPathExtension];
            NSRange r = [base rangeOfString:@"WBAB2Configuration" options:NSBackwardsSearch];
            NSString *prefix = r.location == NSNotFound ? base : [base substringToIndex:r.location];
            prefix = [prefix stringByTrimmingCharactersInSet:
                      [NSCharacterSet characterSetWithCharactersInString:@"_- "]];
            f.uid = prefix.length ? prefix : name;
        }
        NSDictionary *root = WBReadPlist(f.path);
        f.dict = root[kABDictKey] ?: @{};
        [files addObject:f];
    }
    [files sortUsingComparator:^NSComparisonResult(WBABFile *a, WBABFile *b) {
        return [a.name compare:b.name];
    }];
    for (WBABFile *f in files) {
        NSString *lg = [self stringValueForKey:@"p_current_liquidGlass_tab_enable" inDict:f.dict];
        NSString *gs = [self stringValueForKey:@"p_feed_detail_dyna_bottom_bar_glass_search_enable" inDict:f.dict];
        NSString *gh = [self stringValueForKey:@"p_enable_feed_detail_glass_height" inDict:f.dict];
        f.liquidGlassOn = [lg.lowercaseString isEqualToString:@"true"] || [lg isEqualToString:@"1"];
        f.glassSearchOn = [gs.lowercaseString isEqualToString:@"true"] || [gs isEqualToString:@"1"];
        f.glassHeightOn = [gh.lowercaseString isEqualToString:@"true"] || [gh isEqualToString:@"1"];
    }
    return files;
}

+ (NSString *)stringValueForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [(NSNumber *)value boolValue] ? @"true" : @"false";
    return nil;
}

+ (NSDictionary<NSString *, NSString *> *)valuesForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        NSString *v = [self stringValueForKey:key inDict:f.dict];
        out[f.uid] = v ?: @"(缺失)";
    }
    return out;
}

+ (BOOL)isKeyOn:(NSString *)key inPreferences:(NSString *)prefsDir {
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        NSString *v = [self stringValueForKey:key inDict:f.dict];
        if ([v.lowercaseString isEqualToString:@"true"] || [v isEqualToString:@"1"]) return YES;
    }
    // Alchemy 里也可能有同名实验。
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSDictionary *main = WBReadPlist(mainPath);
    for (NSString *k in main) {
        if (![k hasPrefix:kAlchemyPrefix]) continue;
        NSDictionary *session = main[k];
        for (NSDictionary *item in session[@"datas"]) {
            if (![item[@"name"] isEqualToString:key]) continue;
            id v = item[@"values"];
            if ([v isKindOfClass:NSNumber.class] && [v boolValue]) return YES;
            if ([v isKindOfClass:NSString.class] &&
                ([((NSString *)v).lowercaseString isEqualToString:@"true"] || [(NSString *)v isEqualToString:@"1"])) return YES;
        }
    }
    return NO;
}

#pragma mark - 快照

static NSString *WBSnapshotKey(NSString *prefsDir, NSString *key) {
    return [NSString stringWithFormat:@"wblab.orig.%@|%@", prefsDir, key];
}

+ (BOOL)hasSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    return [NSUserDefaults.standardUserDefaults dataForKey:WBSnapshotKey(prefsDir, key)] != nil;
}

/// 记录三类位置在写之前的原始状态。
+ (NSDictionary *)captureSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSMutableDictionary *snap = [NSMutableDictionary dictionary];
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        NSDictionary *dict = WBReadPlist(f.path)[kABDictKey] ?: @{};
        BOOL existed = dict[key] != nil;
        files[f.name] = @{@"existed": @(existed), @"value": existed ? dict[key] : [NSNull null]};
    }
    snap[@"files"] = files;

    NSMutableDictionary *alchemy = [NSMutableDictionary dictionary];
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSMutableDictionary *main = WBReadPlist(mainPath);
    for (NSString *k in main) {
        if (![k hasPrefix:kAlchemyPrefix]) continue;
        NSString *uid = [k substringFromIndex:kAlchemyPrefix.length];
        for (NSDictionary *item in main[k][@"datas"]) {
            if ([item[@"name"] isEqualToString:key]) {
                alchemy[uid] = @{@"existed": @YES, @"value": item[@"values"] ?: [NSNull null]};
                break;
            }
        }
    }
    snap[@"alchemy"] = alchemy;
    return snap;
}

+ (void)saveSnapshot:(NSDictionary *)snap forKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSData *data = [NSJSONSerialization dataWithJSONObject:snap options:0 error:nil];
    if (data) [NSUserDefaults.standardUserDefaults setObject:data forKey:WBSnapshotKey(prefsDir, key)];
}

+ (void)clearSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:WBSnapshotKey(prefsDir, key)];
}

#pragma mark - 写入

+ (WBWriteResult *)setKey:(NSString *)key on:(BOOL)on inPreferences:(NSString *)prefsDir {
    if (!prefsDir.length) return [WBWriteResult fail:@"没有定位到微博偏好目录"];
    if (![self hasSnapshotForKey:key inPreferences:prefsDir]) {
        NSDictionary *snap = [self captureSnapshotForKey:key inPreferences:prefsDir];
        [self saveSnapshot:snap forKey:key inPreferences:prefsDir];
    }

    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    NSError *error = nil;
    NSString *value = on ? @"true" : @"false";
    id alchemyValue = @(on);

    NSArray<WBABFile *> *abFiles = [self abFilesInPreferences:prefsDir];
    if (!abFiles.count && ![[NSFileManager defaultManager] fileExistsAtPath:
                            [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"]]) {
        return [WBWriteResult fail:@"没有找到 WBAB2 配置文件或 com.sina.weibo.plist"];
    }
    for (WBABFile *f in abFiles) {
        NSMutableDictionary *root = WBReadPlist(f.path);
        if (!root) { error = [NSError errorWithDomain:@"WBDuoGlass" code:2
                                             userInfo:@{NSLocalizedDescriptionKey:
                                                            [NSString stringWithFormat:@"读取 %@ 失败", f.name]}];
            break; }
        NSMutableDictionary *dict = root[kABDictKey];
        if (![dict isKindOfClass:NSMutableDictionary.class]) {
            dict = [NSMutableDictionary dictionary];
            root[kABDictKey] = dict;
        }
        dict[key] = value;
        if (!WBWritePlist(root, f.path, &error)) break;
        [changed addObject:f.name];
    }
    if (error) return [WBWriteResult fail:error.localizedDescription];

    // Alchemy：只更新已经存在的实验条目（不主动新增，避免客户端解析未知结构）。
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSMutableDictionary *main = WBReadPlist(mainPath);
    if (main) {
        BOOL touched = NO;
        for (NSString *k in main) {
            if (![k hasPrefix:kAlchemyPrefix]) continue;
            NSMutableDictionary *session = main[k];
            if (![session isKindOfClass:NSMutableDictionary.class]) continue;
            NSMutableArray *datas = session[@"datas"];
            if (![datas isKindOfClass:NSMutableArray.class]) continue;
            for (NSMutableDictionary *item in datas) {
                if (![item isKindOfClass:NSMutableDictionary.class]) continue;
                if (![item[@"name"] isEqualToString:key]) continue;
                item[@"values"] = alchemyValue;
                touched = YES;
            }
        }
        if (touched && WBWritePlist(main, mainPath, &error)) {
            [changed addObject:@"com.sina.weibo.plist (Alchemy)"];
        } else if (touched) {
            return [WBWriteResult fail:[NSString stringWithFormat:@"Alchemy 写入失败：%@", error.localizedDescription]];
        }
    }

    if (!changed.count) {
        return [WBWriteResult fail:[NSString stringWithFormat:
                                   @"没有匹配的配置文件，%@ 未写入。请把「诊断」页内容发我。", key]];
    }
    return [WBWriteResult ok:[NSString stringWithFormat:@"%@ = %@，已写 %lu 个文件",
                             key, on ? @"true" : @"false", (unsigned long)changed.count]
                       paths:changed];
}

+ (WBWriteResult *)restoreKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSData *data = [NSUserDefaults.standardUserDefaults dataForKey:WBSnapshotKey(prefsDir, key)];
    if (!data) return [WBWriteResult fail:@"没有该键的原始快照（可能从未在本机修改过）"];
    NSDictionary *snap = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![snap isKindOfClass:NSDictionary.class]) return [WBWriteResult fail:@"快照损坏"];

    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    NSError *error = nil;

    NSDictionary *files = snap[@"files"] ?: @{};
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        NSDictionary *state = files[f.name];
        if (!state) continue;
        NSMutableDictionary *root = WBReadPlist(f.path);
        if (!root) continue;
        NSMutableDictionary *dict = root[kABDictKey];
        if (![dict isKindOfClass:NSMutableDictionary.class]) {
            dict = [NSMutableDictionary dictionary];
            root[kABDictKey] = dict;
        }
        if ([state[@"existed"] boolValue]) {
            dict[key] = state[@"value"];
        } else {
            [dict removeObjectForKey:key];
        }
        if (!WBWritePlist(root, f.path, &error)) return [WBWriteResult fail:error.localizedDescription];
        [changed addObject:f.name];
    }

    NSDictionary *alchemy = snap[@"alchemy"] ?: @{};
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSMutableDictionary *main = WBReadPlist(mainPath);
    if (main) {
        BOOL touched = NO;
        for (NSString *k in main) {
            if (![k hasPrefix:kAlchemyPrefix]) continue;
            NSString *uid = [k substringFromIndex:kAlchemyPrefix.length];
            NSDictionary *state = alchemy[uid];
            if (!state) continue;
            NSMutableDictionary *session = main[k];
            NSMutableArray *datas = session[@"datas"];
            if (![datas isKindOfClass:NSMutableArray.class]) continue;
            if ([state[@"existed"] boolValue]) {
                for (NSMutableDictionary *item in datas) {
                    if ([item[@"name"] isEqualToString:key]) { item[@"values"] = state[@"value"]; touched = YES; }
                }
            } else {
                NSUInteger before = datas.count;
                [datas filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, id bindings) {
                    return ![item[@"name"] isEqualToString:key];
                }]];
                if (datas.count != before) touched = YES;
            }
        }
        if (touched && WBWritePlist(main, mainPath, &error)) {
            [changed addObject:@"com.sina.weibo.plist (Alchemy)"];
        }
    }

    [self clearSnapshotForKey:key inPreferences:prefsDir];
    return [WBWriteResult ok:[NSString stringWithFormat:@"%@ 已还原（%lu 个文件）",
                             key, (unsigned long)changed.count] paths:changed];
}

+ (BOOL)isLocked:(NSString *)prefsDir {
    return WBPrefsLocked(prefsDir);
}

+ (BOOL)weiboRunning {
    return WBProcessIsRunning(@"Weibo");
}

#pragma mark - 诊断

+ (NSString *)diagnosticsInPreferences:(NSString *)prefsDir {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"目录：%@\n", prefsDir ?: @"未定位"];
    if (!prefsDir.length) return out;

    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:prefsDir error:nil];
    [out appendFormat:@"文件数：%lu\n", (unsigned long)items.count];
    [out appendFormat:@"账号：%@\n", [[self accountsInPreferences:prefsDir] componentsJoinedByString:@", "] ?: @"无"];

    [out appendString:@"\n── AB 文件 ──\n"];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:f.path error:nil];
        [out appendFormat:@"%@\n  大小 %@，AB 键 %lu 个\n", f.name,
         attrs[NSFileSize] ? [NSString stringWithFormat:@"%.1f KB", [attrs[NSFileSize] doubleValue] / 1024.0] : @"?",
         (unsigned long)f.dict.count];
        [out appendFormat:@"  液态玻璃底栏 %@ · 玻璃搜索 %@ · 玻璃高度 %@\n",
         f.liquidGlassOn ? @"开" : @"关/缺失", f.glassSearchOn ? @"开" : @"关/缺失", f.glassHeightOn ? @"开" : @"关/缺失"];
    }
    id lg = [self valuesForKey:@"p_current_liquidGlass_tab_enable" inPreferences:prefsDir];
    [out appendFormat:@"\np_current_liquidGlass_tab_enable：%@\n", lg];
    [out appendFormat:@"缓存锁定：%@\n", [self isLocked:prefsDir] ? @"已锁" : @"未锁"];
    [out appendFormat:@"微博进程：%@\n", [self weiboRunning] ? @"运行中" : @"未运行"];
    return out;
}

#pragma mark - 备份

+ (NSString *)backupRoot {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"Backups/WBDuoGlass"];
}

+ (WBWriteResult *)backupPreferences:(NSString *)prefsDir {
    if (!prefsDir.length) return [WBWriteResult fail:@"没有定位到微博偏好目录"];
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *name = [fmt stringFromDate:[NSDate date]];
    NSString *dir = [[self backupRoot] stringByAppendingPathComponent:name];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *err = nil;
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&err]) {
        return [WBWriteResult fail:[NSString stringWithFormat:@"创建备份目录失败：%@",
                                     err.localizedDescription ?: @"未知错误"]];
    }

    NSMutableDictionary *manifest = [NSMutableDictionary dictionary];
    manifest[@"prefs"] = prefsDir;
    manifest[@"date"] = name;
    NSMutableArray *copied = [NSMutableArray array];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        NSData *data = [NSData dataWithContentsOfFile:f.path options:0 error:nil];
        if (!data) continue;
        NSString *dst = [dir stringByAppendingPathComponent:f.name];
        if ([data writeToFile:dst atomically:YES]) [copied addObject:f.name];
    }
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSData *mainData = [NSData dataWithContentsOfFile:mainPath options:0 error:nil];
    if (mainData && [mainData writeToFile:[dir stringByAppendingPathComponent:@"com.sina.weibo.plist"] atomically:YES]) {
        [copied addObject:@"com.sina.weibo.plist"];
    }
    manifest[@"files"] = copied;
    NSData *mData = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:nil];
    [mData writeToFile:[dir stringByAppendingPathComponent:@"manifest.json"] atomically:YES];

    // 只保留最近 10 份。
    NSArray<NSString *> *dirs = [fm contentsOfDirectoryAtPath:[self backupRoot] error:nil];
    NSMutableArray *sorted = [dirs sortedArrayUsingSelector:@selector(compare:)].mutableCopy;
    while (sorted.count > 10) {
        [fm removeItemAtPath:[[self backupRoot] stringByAppendingPathComponent:sorted.firstObject] error:nil];
        [sorted removeObjectAtIndex:0];
    }
    if (!copied.count) return [WBWriteResult fail:@"没有可备份的配置文件"];
    return [WBWriteResult ok:[NSString stringWithFormat:@"%@（%lu 个文件）", name, (unsigned long)copied.count]
                       paths:copied];
}

+ (NSArray<NSDictionary *> *)listBackups {
    NSString *root = [self backupRoot];
    NSArray<NSString *> *dirs = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil];
    NSMutableArray *out = [NSMutableArray array];
    NSArray<NSString *> *sorted = [dirs sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *name in [sorted reverseObjectEnumerator]) {
        NSString *path = [root stringByAppendingPathComponent:name];
        NSNumber *size = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil][NSFileSize];
        [out addObject:@{@"name": name, @"path": path, @"size": size ?: @0}];
    }
    return out;
}

+ (WBWriteResult *)restoreBackupNamed:(NSString *)name toPreferences:(NSString *)prefsDir {
    NSString *src = [[self backupRoot] stringByAppendingPathComponent:name];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:src]) return [WBWriteResult fail:@"备份不存在"];
    // 先解锁目标文件
    WBSetPrefsLocked(prefsDir, NO);
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:src error:nil];
    NSMutableArray<NSString *> *copied = [NSMutableArray array];
    for (NSString *file in files) {
        if (![file hasSuffix:@".plist"]) continue;
        NSString *dst = [prefsDir stringByAppendingPathComponent:file];
        if ([fm fileExistsAtPath:dst]) [fm removeItemAtPath:dst error:nil];
        NSError *err = nil;
        if (![fm copyItemAtPath:[src stringByAppendingPathComponent:file] toPath:dst error:&err]) {
            return [WBWriteResult fail:[NSString stringWithFormat:@"复制备份失败：%@",
                                        err.localizedDescription ?: @"未知错误"]];
        }
        chmod(dst.fileSystemRepresentation, 0600);
        [copied addObject:file];
    }
    if (!copied.count) return [WBWriteResult fail:@"备份里没有 plist"];
    return [WBWriteResult ok:[NSString stringWithFormat:@"已还原 %@", name] paths:copied];
}

@end