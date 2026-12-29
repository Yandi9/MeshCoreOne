// Test tool only, not part of the app. Turns on the CarPlay session of a simulator, which Device Hub no longer offers.
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
static void list(Class c, NSArray *words) {
  for (; c && c != NSObject.class; c = class_getSuperclass(c)) { unsigned n; Method *m = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) { NSString *s = NSStringFromSelector(method_getName(m[i]));
      for (NSString *w in words) if ([s rangeOfString:w options:NSCaseInsensitiveSearch].length) { printf("  -[%s %s] %s\n", class_getName(c), s.UTF8String, method_getTypeEncoding(m[i])); break; } } }
}
int main(int argc, char **argv) { @autoreleasepool {
  if (!dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW)) { printf("%s\n", dlerror()); return 1; }
  NSError *e = nil; Class C = NSClassFromString(@"SimServiceContext");
  id ctx = ((id(*)(id, SEL, id, NSError **))objc_msgSend)(C, NSSelectorFromString(@"sharedServiceContextForDeveloperDir:error:"), @(argv[2]), &e);
  id set = ((id(*)(id, SEL, NSError **))objc_msgSend)(ctx, NSSelectorFromString(@"defaultDeviceSetWithError:"), &e);
  if (!set) { printf("no devices: %s\n", e.description.UTF8String); return 1; }
  for (id d in [set valueForKey:@"devices"]) {
    if (![[[d valueForKey:@"UDID"] UUIDString] isEqual:@(argv[1])]) continue;
    list([d class], @[@"carplay", @"hid", @"display", @"screen"]);
    SEL s = NSSelectorFromString(@"enableCarPlay:error:"), s1 = NSSelectorFromString(@"enableCarPlay:");
    BOOL on = argc < 4 || strcmp(argv[3], "off");
    if ([d respondsToSelector:s]) printf("enabled %d\n", ((BOOL(*)(id, SEL, BOOL, NSError **))objc_msgSend)(d, s, on, &e));
    else if ([d respondsToSelector:s1]) printf("enabled %d\n", ((BOOL(*)(id, SEL, NSError **))objc_msgSend)(d, s1, &e));
    else printf("no such method\n");
    if (e) printf("error %s\n", e.description.UTF8String);
  }
} return 0; }
