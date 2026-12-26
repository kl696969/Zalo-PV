// SPDX-License-Identifier: GPL-3.0-or-later
// A re-signed Zalo has no iCloud entitlement. CloudKit then raises an
// Objective-C exception the first time Zalo asks for its container, and the app
// dies: that is what "Khôi phục dữ liệu từ zCloud -> Tiếp tục với Apple" did.
// Zalo only needs three things from CloudKit there (the default container, its
// account status and the user record id) and already handles "no iCloud
// account", so those three are answered with exactly that when CloudKit refuses.
// With a proper entitlement nothing here changes: the real container is used.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "Header.h"

static NSError *ZPVNoCloudError(void) {
	return [NSError errorWithDomain:@"CKErrorDomain" code:9 /* CKErrorNotAuthenticated */
	                       userInfo:@{ NSLocalizedDescriptionKey : @"iCloud is not available to this build." }];
}

// Stands in for a CKContainer CloudKit would not give us.
@interface ZPVNoCloudContainer : NSObject
@end
@implementation ZPVNoCloudContainer
- (void)accountStatusWithCompletionHandler:(void (^)(NSInteger, NSError *))handler {
	if (!handler) return;
	dispatch_async(dispatch_get_main_queue(), ^{ handler(3 /* CKAccountStatusNoAccount */, nil); });
}
- (void)fetchUserRecordIDWithCompletionHandler:(void (^)(id, NSError *))handler {
	if (!handler) return;
	dispatch_async(dispatch_get_main_queue(), ^{ handler(nil, ZPVNoCloudError()); });
}
- (NSString *)containerIdentifier { return nil; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
	return [NSMethodSignature signatureWithObjCTypes:"@@:"];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
	void *none = NULL;   // nil / 0 for anything else, instead of a crash
	[invocation setReturnValue:&none];
}
@end

static NSString *ZPVWhere(NSException *e) {
	NSArray *stack = e.callStackSymbols;
	NSUInteger n = MIN((NSUInteger)6, stack.count);
	return n ? [[stack subarrayWithRange:NSMakeRange(0, n)] componentsJoinedByString:@" | "] : @"-";
}

static void ZPVReplaceClassMethod(Class cls, SEL sel, id block) {
	Method m = class_getClassMethod(cls, sel);
	if (!m) return;
	method_setImplementation(m, imp_implementationWithBlock(block));
}

static void ZPVReplaceInstanceMethod(Class cls, SEL sel, id (^make)(IMP original)) {
	Method m = class_getInstanceMethod(cls, sel);
	if (!m) return;
	method_setImplementation(m, imp_implementationWithBlock(make(method_getImplementation(m))));
}

static void ZPVInstallCloudGuard(void) {
	Class ck = NSClassFromString(@"CKContainer");
	if (!ck) return;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		Class meta = object_getClass(ck);
		Method d = class_getClassMethod(ck, @selector(defaultContainer));
		if (d) {
			IMP orig = method_getImplementation(d);
			ZPVReplaceClassMethod(ck, @selector(defaultContainer), ^id(id self) {
				@try { return ((id (*)(id, SEL))orig)(self, @selector(defaultContainer)); }
				@catch (NSException *e) {
					ZCLog(@"cloud: CloudKit refused defaultContainer (%@: %@) at %@", e.name, e.reason, ZPVWhere(e));
					return [ZPVNoCloudContainer new];
				}
			});
		}
		Method w = class_getClassMethod(ck, @selector(containerWithIdentifier:));
		if (w) {
			IMP orig = method_getImplementation(w);
			ZPVReplaceClassMethod(ck, @selector(containerWithIdentifier:), ^id(id self, NSString *ident) {
				@try { return ((id (*)(id, SEL, id))orig)(self, @selector(containerWithIdentifier:), ident); }
				@catch (NSException *e) {
					ZCLog(@"cloud: CloudKit refused container %@ (%@: %@) at %@", ident, e.name, e.reason, ZPVWhere(e));
					return [ZPVNoCloudContainer new];
				}
			});
		}
		(void)meta;
		ZPVReplaceInstanceMethod(ck, @selector(accountStatusWithCompletionHandler:), ^id(IMP orig) {
			return ^(id self, void (^handler)(NSInteger, NSError *)) {
				@try { ((void (*)(id, SEL, id))orig)(self, @selector(accountStatusWithCompletionHandler:), handler); }
				@catch (NSException *e) {
					ZCLog(@"cloud: accountStatus refused (%@: %@)", e.name, e.reason);
					if (handler) dispatch_async(dispatch_get_main_queue(), ^{ handler(3, nil); });
				}
			};
		});
		ZPVReplaceInstanceMethod(ck, @selector(fetchUserRecordIDWithCompletionHandler:), ^id(IMP orig) {
			return ^(id self, void (^handler)(id, NSError *)) {
				@try { ((void (*)(id, SEL, id))orig)(self, @selector(fetchUserRecordIDWithCompletionHandler:), handler); }
				@catch (NSException *e) {
					ZCLog(@"cloud: fetchUserRecordID refused (%@: %@)", e.name, e.reason);
					if (handler) dispatch_async(dispatch_get_main_queue(), ^{ handler(nil, ZPVNoCloudError()); });
				}
			};
		});
		ZCLog(@"cloud: guard installed");
	});
}

// Whatever kills the app next leaves its name and where it came from in the log.
static NSUncaughtExceptionHandler *ZPVPreviousHandler, *ZPVFirstHandler;
static void ZPVLogException(NSException *e) {
	// Each of two handlers may have the other as the one before it: once round, then on to
	// the one that was there first (Zalo's own report).
	static int times;
	if (++times > 1) {
		if (times == 2 && ZPVFirstHandler && ZPVFirstHandler != ZPVPreviousHandler) ZPVFirstHandler(e);
		return;
	}
	ZCLog(@"CRASH exception %@: %@ at %@", e.name, e.reason, ZPVWhere(e));
	if (ZPVPreviousHandler) ZPVPreviousHandler(e);
}
static void ZPVInstallExceptionLog(void) {
	NSUncaughtExceptionHandler *current = NSGetUncaughtExceptionHandler();
	if (current == ZPVLogException) return;
	if (!ZPVFirstHandler) ZPVFirstHandler = current;
	ZPVPreviousHandler = current;
	NSSetUncaughtExceptionHandler(ZPVLogException);
}

void ZPVInstallCloudProtection(void) {
	if (fbpIsAppExtensionProcess()) return;
	ZPVInstallExceptionLog();
	ZPVInstallCloudGuard();
	// Other code may install its own handler or load CloudKit later: look again.
	for (NSNumber *delay in @[ @1.5, @5, @15 ])
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
		               dispatch_get_main_queue(), ^{
			ZPVInstallExceptionLog();
			ZPVInstallCloudGuard();
		});
}
