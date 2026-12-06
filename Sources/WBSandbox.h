//
//  WBSandbox.h
//  微博版：沙盒扩展获取 + 微博数据容器/偏好目录定位。
//  沙盒授权部分移植自 PIE-xu/WCDuoGlass（GPL-3.0），worse_query 来自 forcequitOS。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 本 App 生效签名里带的所有 App Group。
NSArray<NSString *> *WBEntitledAppGroups(void);

/// 选出一个可用的 App Group。
NSString *_Nullable WBResolvedAppGroup(void);

/// 手动指定 App Group（nil / 空串清除），用于签名工具改写 Group 的情况。
void WBSetAppGroupOverride(NSString *_Nullable group);
NSString *_Nullable WBAppGroupOverride(void);

/// 为 path 申请沙盒扩展，成功返回 handle（>=0）。
int64_t WBGrantAccess(NSString *path, NSString *_Nullable *_Nullable method);

/// 释放 handle。
void WBReleaseAccess(int64_t handle);

/// 定位微博数据容器（LSApplicationProxy → container_query → inode 反查）。
NSString *_Nullable WBWeiboDataContainer(NSString *_Nullable *_Nullable diagnostic);

/// 返回微博容器里的 Library/Preferences 目录（含 WBAB2 配置时才算命中）。
NSArray<NSString *> *WBPreferencesDirectories(NSString *_Nullable *_Nullable diagnostic);

/// 微博的 AB 配置文件加/去 UF_IMMUTABLE，防止启动后服务端配置回写覆盖。
BOOL WBSetPrefsLocked(NSString *prefsDir, BOOL locked);
BOOL WBPrefsLocked(NSString *prefsDir);

/// 进程是否在运行。
BOOL WBProcessIsRunning(NSString *name);

/// 完整诊断文本（App Group、容器、偏好目录、授权结果）。
NSString *WBAppGroupDiagnostics(void);

/// 容器文件清单：Library、Preferences 列表 + 全容器搜 WBAB2 / com.sina.weibo 文件。
NSString *WBContainerListing(NSString *_Nullable container, NSString *_Nullable *_Nullable diagnostic);

NS_ASSUME_NONNULL_END