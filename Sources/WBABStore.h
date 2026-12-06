// SPDX-License-Identifier: GPL-3.0-only
//
//  WBABStore.h
//  微博 AB 实验配置（WBAB2 / Alchemy）读写引擎。
//  微博的液态玻璃开关不在本地 UserDefaults，而是服务端 AB 实验下发，
//  落盘在 Library/Preferences 的 WBAB2GlobalConfiguration.plist、
//  <uid>_WBAB2Configuration.plist 以及 com.sina.weibo.plist 的
//  com.mobileconfig.alchemy.session-user-<uid> 里。直接改这几个文件。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 一条写操作的结果。
@interface WBWriteResult : NSObject
@property (nonatomic, assign) BOOL ok;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSArray<NSString *> *changedPaths;
+ (instancetype)ok:(NSString *)message paths:(NSArray<NSString *> *)paths;
+ (instancetype)fail:(NSString *)message;
@end

/// 一份 AB 配置文件的概况。
@interface WBABFile : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *name;       // 文件名
@property (nonatomic, copy) NSString *uid;        // "Global" 或账号 uid
@property (nonatomic, strong) NSDictionary *dict; // WBAB2ServerABDictionaryConfiguration
@property (nonatomic, assign) BOOL liquidGlassOn;
@property (nonatomic, assign) BOOL glassSearchOn;
@property (nonatomic, assign) BOOL glassHeightOn;
@end

@interface WBABStore : NSObject

/// 已发现的账号 uid（来自 <uid>_WBAB2Configuration.plist）。
+ (NSArray<NSString *> *)accountsInPreferences:(NSString *)prefsDir;

/// 全部 AB 配置文件（Global + 每个账号）。
+ (NSArray<WBABFile *> *)abFilesInPreferences:(NSString *)prefsDir;

/// 读某个键当前是否开启（任一文件为 true 即视为开启）。
+ (BOOL)isKeyOn:(NSString *)key inPreferences:(NSString *)prefsDir;
/// 逐文件读取键值（文件 → value 字符串），用于界面展示。
+ (NSDictionary<NSString *, NSString *> *)valuesForKey:(NSString *)key inPreferences:(NSString *)prefsDir;

/// 写键：WBAB2 各文件写入 "true"/"false"，Alchemy 会话里已有的条目同步更新。
/// 第一次写入前会记录原始值（快照），用于精准还原。
+ (WBWriteResult *)setKey:(NSString *)key on:(BOOL)on inPreferences:(NSString *)prefsDir;

/// 按快照还原某个键（原本没有的键会被删除）。
+ (WBWriteResult *)restoreKey:(NSString *)key inPreferences:(NSString *)prefsDir;
+ (BOOL)hasSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir;

/// 是否已锁缓存（AB 文件加了 UF_IMMUTABLE）。
+ (BOOL)isLocked:(NSString *)prefsDir;

/// 完整诊断文本。
+ (NSString *)diagnosticsInPreferences:(NSString *)prefsDir;

/// 备份 / 还原。
+ (NSString *_Nullable)backupPreferences:(NSString *)prefsDir error:(NSError **)error;
+ (NSArray<NSDictionary *> *)listBackups;
+ (BOOL)restoreBackupNamed:(NSString *)name toPreferences:(NSString *)prefsDir error:(NSError **)error;

/// 写入前要确认微博已退出（否则启动后会用内存里的实验表覆盖）。
+ (BOOL)weiboRunning;

@end

NS_ASSUME_NONNULL_END