// Test tool only, not part of the app. Apple's CarPlay app aborts in the iOS 27 simulator because CarKit lacks
// methods it calls. This answers those calls with nothing, so the car screen can start.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
static long long nothing(id self, SEL s) { return 0; }
static BOOL (*original)(id, SEL, SEL);
static BOOL resolve(id cls, SEL _cmd, SEL s) {
  const char *n = class_getName(cls);
  if (!strncmp(n, "CAR", 3) || !strncmp(n, "CRS", 3) || !strncmp(n, "DB", 2)) {
    NSLog(@"mc1shim added -[%s %s]", n, sel_getName(s)); return class_addMethod(cls, s, (IMP)nothing, "q@:"); }
  return original(cls, _cmd, s);
}
__attribute__((constructor)) static void start(void) {
  if (strcmp(getprogname(), "CarPlay")) return;
  dlopen("/System/Library/PrivateFrameworks/CarKit.framework/CarKit", RTLD_NOW);
  Method m = class_getClassMethod(NSObject.class, @selector(resolveInstanceMethod:));
  original = (void *)method_setImplementation(m, (IMP)resolve);
  NSLog(@"mc1shim ready");
}
