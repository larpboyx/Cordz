#import "CDAstral.h"
#import "CDSettings.h"
#import "CDFeatures.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Security/Security.h>
#import <sqlite3.h>
#import "CDMods.h"
#import "CDModsInternal.h"

// Clean-room astral.* shim on top of Pluto 0.14.0 (MIT, fetched pinned by
// scripts/fetch-pluto.sh). Cordz implements the common API surface itself;
// anything outside it records an unsupported-API line for Diagnostics
// instead of failing silently. Sandbox: io/os/http/socket/ffi/wasm are
// never opened, require only loads sibling files from the plugin folder,
// and network goes only to manifest network_hosts with permission granted.

#if defined(CORDZ_HAS_PLUTO) && !defined(CORDZ_NO_PLUTO)
#define CD_PLUTO 1
// Pluto headers manage their own linkage (LUA_API carries extern "C" in
// C++); wrapping them in extern "C" breaks the <string>/<string_view>
// includes and the pluto_pushstring std::string overloads in lua.h.
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

// Empty stand-ins for the Pluto libraries excluded from the build, so
// linit.cpp links. The runtime never opens them.
extern "C" {
LUAMOD_API int luaopen_io(lua_State *L) { lua_newtable(L); return 1; }
LUAMOD_API int luaopen_os(lua_State *L) { lua_newtable(L); return 1; }
LUAMOD_API int luaopen_http(lua_State *L) { lua_newtable(L); return 1; }
LUAMOD_API int luaopen_socket(lua_State *L) { lua_newtable(L); return 1; }
LUAMOD_API int luaopen_ffi(lua_State *L) { lua_newtable(L); return 1; }
LUAMOD_API int luaopen_wasm(lua_State *L) { lua_newtable(L); return 1; }
}

// lparser.cpp references Pluto::all_preloaded / all_constexpr, which point
// at the preloaded_* / constexpr_* objects defined in the excluded library
// files. Empty stand-ins (no functions, init opens an empty table) keep the
// link satisfied without compiling io/http/socket/ffi/wasm into the tweak.
namespace Pluto {
static const luaL_Reg CDNoFuncs[] = {{nullptr, nullptr}};
const PreloadedLibrary preloaded_http{PLUTO_HTTPLIBNAME, CDNoFuncs, &luaopen_http};
const PreloadedLibrary preloaded_socket{PLUTO_SOCKETLIBNAME, CDNoFuncs, &luaopen_socket};
const PreloadedLibrary preloaded_ffi{PLUTO_FFILIBNAME, CDNoFuncs, &luaopen_ffi};
const PreloadedLibrary preloaded_wasm{PLUTO_WASMLIBNAME, CDNoFuncs, &luaopen_wasm};
const ConstexprLibrary constexpr_io{"io", CDNoFuncs};
} // namespace Pluto
#else
#define CD_PLUTO 0
#endif

// Defined at the bottom of this file in both the Pluto and no-Pluto
// branches; declared here for CDRuntimeStartPlugin, which stops any
// already-running copy before starting.
// C linkage: CDAstral.m declares these as plain C functions.
extern "C" void CDRuntimeStopPlugin(NSString *pluginID);

static NSMutableDictionary<NSString *, id> *CDRunning;
static NSMutableArray<NSString *> *CDUnsupported;
static NSMutableArray<NSString *> *CDMessageActions;

static void CDNoteUnsupported(NSString *api, NSString *pluginID) {
  if (!CDUnsupported) CDUnsupported = [NSMutableArray array];
  NSString *line = [NSString stringWithFormat:@"%@: astral.%@ unsupported",
                      pluginID ?: @"?", api];
  if (![CDUnsupported containsObject:line]) [CDUnsupported addObject:line];
  if (CDUnsupported.count > 60) [CDUnsupported removeObjectAtIndex:0];
  [CDSettings.shared bumpCounter:@"astral.unsupported"];
  NSLog(@"[Cordz] %@", line);
}

extern "C" NSString *CDRuntimeDescription(void) {
#if CD_PLUTO
  return @"Pluto 0.14.0 (clean-room astral.* shim)";
#else
  return @"unavailable (built with CORDZ_NO_PLUTO=1)";
#endif
}

extern "C" NSString *CDRuntimeDiagnostics(void) {
  NSMutableString *out = [NSMutableString string];
  [out appendFormat:@"Running plugins: %lu\n",
       (unsigned long)(CDRunning ? CDRunning.count : 0)];
  if (CDMessageActions.count)
    [out appendFormat:@"Registered message actions: %@\n",
         [CDMessageActions componentsJoinedByString:@", "]];
  if (CDUnsupported.count) {
    [out appendString:@"Unsupported API calls:\n"];
    for (NSString *line in CDUnsupported)
      [out appendFormat:@"  %@\n", line];
  }
  return out;
}

#if CD_PLUTO

@interface CDPluginContext : NSObject
@property (nonatomic, strong) CDAstralPlugin *plugin;
@property (nonatomic) lua_State *state;
@property (nonatomic, strong) NSMutableArray<NSTimer *> *timers;
@property (nonatomic, strong) NSMutableDictionary *settingsDefs;
@property (nonatomic, strong) NSMutableDictionary *onChange;
@property (nonatomic, strong) NSDictionary *i18n;
@property (nonatomic, strong) NSMutableArray *inserts;
@property (nonatomic, strong) NSMutableArray *messageActions;
@property (nonatomic, strong) NSMutableArray *composerButtons;
@property (nonatomic, strong) NSMutableArray *eventTokens;
@property (nonatomic, strong) NSMutableArray *messageHookTokens;
@property (nonatomic, strong) NSMutableArray *commandNames;
@property (nonatomic) BOOL stopped;
@end
@implementation CDPluginContext
@end

static CDPluginContext *CDContext(lua_State *L) {
  lua_getfield(L, LUA_REGISTRYINDEX, "cordz.context");
  CDPluginContext *ctx = (__bridge CDPluginContext *)lua_touserdata(L, -1);
  lua_pop(L, 1);
  return ctx;
}

static void CDNoteUnsupported(CDPluginContext *ctx, NSString *api) {
  CDNoteUnsupported(api, ctx.plugin.pluginID);
}
static void CDValuesSet(CDPluginContext *ctx, NSString *key, id value);
static void CDFireOnChange(CDPluginContext *ctx, NSString *key);
static BOOL CDHasPermission(CDPluginContext *ctx, NSString *permission) {
  return [ctx.plugin.permissions containsObject:permission];
}

static void CDPushValue(lua_State *L, id value) {
  if (!value || value == NSNull.null) lua_pushnil(L);
  else if ([value isKindOfClass:NSString.class])
    lua_pushstring(L, [value UTF8String]);
  else if ([value isKindOfClass:NSNumber.class]) {
    if (strcmp([value objCType], @encode(BOOL)) == 0)
      lua_pushboolean(L, [value boolValue]);
    else
      lua_pushnumber(L, [value doubleValue]);
  } else if ([value isKindOfClass:NSArray.class]) {
    lua_createtable(L, (int)[value count], 0);
    NSUInteger i = 1;
    for (id item in value) {
      CDPushValue(L, item);
      lua_rawseti(L, -2, (lua_Integer)i++);
    }
  } else if ([value isKindOfClass:NSDictionary.class]) {
    lua_createtable(L, 0, (int)[value count]);
    for (NSString *key in value) {
      CDPushValue(L, value[key]);
      lua_setfield(L, -2, [key UTF8String]);
    }
  } else {
    lua_pushnil(L);
  }
}

static id CDReadValue(lua_State *L, int index) {
  switch (lua_type(L, index)) {
    case LUA_TSTRING: return @(lua_tostring(L, index) ?: "");
    case LUA_TNUMBER: return @(lua_tonumber(L, index));
    case LUA_TBOOLEAN: return @(lua_toboolean(L, index) != 0);
    case LUA_TTABLE: {
      int tableIndex = index < 0 ? index : index;
      lua_Integer count = luaL_len(L, tableIndex);
      NSMutableDictionary *dict = [NSMutableDictionary dictionary];
      NSMutableDictionary *numeric = [NSMutableDictionary dictionary];
      lua_pushnil(L);
      while (lua_next(L, tableIndex < 0 ? tableIndex - 1 : tableIndex) != 0) {
        id value = CDReadValue(L, -1);
        if (lua_type(L, -2) == LUA_TSTRING) {
          NSString *key = @(lua_tostring(L, -2) ?: "");
          if (value) dict[key] = value;
        } else if (lua_type(L, -2) == LUA_TNUMBER) {
          if (value) numeric[@(lua_tointeger(L, -2))] = value;
        }
        lua_pop(L, 1);
      }
      if (count > 0 && dict.count == 0 &&
          (lua_Integer)numeric.count == count) {
        NSMutableArray *array = [NSMutableArray array];
        for (lua_Integer i = 1; i <= count; i++)
          [array addObject:numeric[@(i)] ?: [NSNull null]];
        return array;
      }
      for (NSNumber *key in numeric)
        dict[[key stringValue]] = numeric[key];
      return dict;
    }
    default: return nil;
  }
}

static NSString *CDStorageKey(CDPluginContext *ctx, NSString *key) {
  return [NSString stringWithFormat:@"cordz.astral.storage.%@.%@",
          ctx.plugin.pluginID, key];
}

// --------------------------------------------------------------- astral.* API

static int CDLuaLog(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSMutableArray *parts = [NSMutableArray array];
  for (int i = 1; i <= lua_gettop(L); i++) {
    const char *text = lua_tostring(L, i);
    [parts addObject:text ? @(text) : @"nil"];
  }
  NSLog(@"[Cordz:%@] %@", ctx.plugin.pluginID,
        [parts componentsJoinedByString:@" "]);
  return 0;
}

static int CDLuaToast(lua_State *L) {
  const char *text = lua_tostring(L, 1);
  CDShowToast(text ? @(text) : @"");
  return 0;
}

static int CDLuaDialog(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *title = lua_type(L, 1) == LUA_TTABLE
      ? CDReadValue(L, 1)[@"title"] : @(lua_tostring(L, 1) ?: "Cordz");
  NSString *body = lua_type(L, 1) == LUA_TTABLE
      ? CDReadValue(L, 1)[@"body"] : @(lua_tostring(L, 2) ?: "");
  dispatch_async(dispatch_get_main_queue(), ^{
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
      if ([scene isKindOfClass:UIWindowScene.class])
        for (UIWindow *w in ((UIWindowScene *)scene).windows)
          if (!w.hidden && w.rootViewController) window = w;
    UIViewController *top = window.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    if (!top) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:title ?: ctx.plugin.name
                         message:body ?: @""
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [top presentViewController:alert animated:YES completion:nil];
  });
  return 0;
}

static int CDLuaMessageAction(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  if (!CDHasPermission(ctx, @"ui.message_actions")) {
    CDNoteUnsupported(@"ui.message_actions (permission not granted)",
                      ctx.plugin.pluginID);
    return 0;
  }
  id spec = lua_type(L, 1) == LUA_TTABLE ? CDReadValue(L, 1) : nil;
  NSString *label = [spec isKindOfClass:NSDictionary.class]
      ? (spec[@"label"] ?: spec[@"name"]) : @(lua_tostring(L, 1) ?: "Action");
  if (!CDMessageActions) CDMessageActions = [NSMutableArray array];
  NSString *entry = [NSString stringWithFormat:@"%@ (%@)", label,
                     ctx.plugin.name];
  if (![CDMessageActions containsObject:entry])
    [CDMessageActions addObject:entry];
  [CDSettings.shared bumpCounter:@"astral.messageActions"];
  return 0;
}

static int CDLuaSettingsGet(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *key = @(luaL_checkstring(L, 1));
  id value = [NSUserDefaults.standardUserDefaults
      objectForKey:CDStorageKey(ctx, [@"settings." stringByAppendingString:key])];
  if (value) CDPushValue(L, value);
  else lua_pushvalue(L, 2);
  return 1;
}

static int CDLuaSettingsSet(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *key = @(luaL_checkstring(L, 1));
  id value = CDReadValue(L, 2);
  NSString *storageKey =
      CDStorageKey(ctx, [@"settings." stringByAppendingString:key]);
  if (value)
    [NSUserDefaults.standardUserDefaults setObject:value forKey:storageKey];
  else
    [NSUserDefaults.standardUserDefaults removeObjectForKey:storageKey];
  return 0;
}

static int CDLuaStorageGet(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  if (!CDHasPermission(ctx, @"storage")) {
    CDNoteUnsupported(@"storage.get (permission not granted)",
                      ctx.plugin.pluginID);
    lua_pushnil(L);
    return 1;
  }
  NSString *key = @(luaL_checkstring(L, 1));
  CDPushValue(L, [NSUserDefaults.standardUserDefaults
                     objectForKey:CDStorageKey(ctx, key)]);
  return 1;
}

static int CDLuaStorageSet(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  if (!CDHasPermission(ctx, @"storage")) {
    CDNoteUnsupported(@"storage.set (permission not granted)",
                      ctx.plugin.pluginID);
    return 0;
  }
  NSString *key = @(luaL_checkstring(L, 1));
  id value = CDReadValue(L, 2);
  if (value)
    [NSUserDefaults.standardUserDefaults setObject:value
                                            forKey:CDStorageKey(ctx, key)];
  else
    [NSUserDefaults.standardUserDefaults
        removeObjectForKey:CDStorageKey(ctx, key)];
  return 0;
}

static int CDLuaTimeAfter(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  double ms = lua_tonumber(L, 1);
  BOOL repeating = lua_toboolean(L, lua_upvalueindex(1)) != 0;
  lua_pushvalue(L, 2);
  int ref = luaL_ref(L, LUA_REGISTRYINDEX);
  __weak CDPluginContext *weakCtx = ctx;
  NSTimer *timer = [NSTimer
      scheduledTimerWithTimeInterval:MAX(ms, 1) / 1000.0 repeats:repeating
                               block:^(__unused NSTimer *t) {
    CDPluginContext *strong = weakCtx;
    if (!strong || !strong.state) return;
    lua_rawgeti(strong.state, LUA_REGISTRYINDEX, ref);
    if (lua_pcall(strong.state, 0, 0, 0) != LUA_OK) {
      NSLog(@"[Cordz:%@] timer error: %s", strong.plugin.pluginID,
            lua_tostring(strong.state, -1) ?: "?");
      lua_pop(strong.state, 1);
    }
    if (!repeating)
      luaL_unref(strong.state, LUA_REGISTRYINDEX, ref);
  }];
  [ctx.timers addObject:timer];
  lua_pushinteger(L, (lua_Integer)ctx.timers.count);
  return 1;
}

static int CDLuaJSONEncode(lua_State *L) {
  id value = CDReadValue(L, 1);
  NSData *data = value ? [NSJSONSerialization dataWithJSONObject:value
                                                         options:0 error:nil]
                       : nil;
  NSString *text = data ? [[NSString alloc] initWithData:data
                                                encoding:NSUTF8StringEncoding]
                        : @"null";
  lua_pushstring(L, [text UTF8String]);
  return 1;
}

static int CDLuaJSONDecode(lua_State *L) {
  const char *text = lua_tostring(L, 1);
  NSData *data = text ? [@(text) dataUsingEncoding:NSUTF8StringEncoding] : nil;
  id value = data ? [NSJSONSerialization JSONObjectWithData:data
                                                    options:0 error:nil]
                  : nil;
  CDPushValue(L, value);
  return 1;
}


static BOOL CDHostAllowed(CDPluginContext *ctx, NSString *host) {
  for (NSString *pattern in ctx.plugin.networkHosts) {
    if ([pattern hasPrefix:@"*."]) {
      NSString *suffix = [pattern substringFromIndex:1]; // ".example.com"
      if ([host hasSuffix:suffix] ||
          [host isEqualToString:[pattern substringFromIndex:2]])
        return YES;
    } else if ([host isEqualToString:pattern]) {
      return YES;
    }
  }
  return NO;
}

static int CDLuaNetFetch(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *urlText = @(luaL_checkstring(L, 1));
  NSURL *url = [NSURL URLWithString:urlText];
  int callbackIndex = 0;
  for (int i = 2; i <= lua_gettop(L); i++)
    if (lua_isfunction(L, i)) callbackIndex = i;
  int callbackRef = LUA_NOREF;
  if (callbackIndex) {
    lua_pushvalue(L, callbackIndex);
    callbackRef = luaL_ref(L, LUA_REGISTRYINDEX);
  }
  void (^finish)(NSString *, NSString *) = ^(NSString *body, NSString *error) {
    if (callbackRef == LUA_NOREF || !ctx.state) return;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!ctx.state) return;
      lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, callbackRef);
      if (body) lua_pushstring(ctx.state, [body UTF8String]);
      else lua_pushnil(ctx.state);
      if (error) lua_pushstring(ctx.state, [error UTF8String]);
      else lua_pushnil(ctx.state);
      lua_pcall(ctx.state, 2, 0, 0);
      luaL_unref(ctx.state, LUA_REGISTRYINDEX, callbackRef);
    });
  };
  if (!CDHasPermission(ctx, @"network") || !url.host ||
      !CDHostAllowed(ctx, url.host)) {
    CDNoteUnsupported([NSString stringWithFormat:
        @"net.fetch(%@) not in manifest network_hosts", url.host ?: urlText],
        ctx.plugin.pluginID);
    finish(nil, @"host not allowed by plugin manifest");
    return 0;
  }
  [[[NSURLSession sharedSession]
      dataTaskWithURL:url
      completionHandler:^(NSData *data, NSURLResponse *response,
                          NSError *error) {
    if (error || !data) {
      finish(nil, error.localizedDescription ?: @"network error");
    } else {
      finish([[NSString alloc] initWithData:data
                                   encoding:NSUTF8StringEncoding] ?: @"",
             nil);
    }
  }] resume];
  return 0;
}

static int CDLuaRequire(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *name = @(luaL_checkstring(L, 1));
  if ([name containsString:@".."] || [name hasPrefix:@"/"]) {
    lua_pushnil(L);
    lua_pushstring(L, "require is limited to the plugin folder");
    return 2;
  }
  NSString *path = [[ctx.plugin.directory
      stringByAppendingPathComponent:name]
      stringByAppendingPathExtension:@"lua"];
  NSString *source = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
  if (!source) {
    lua_pushnil(L);
    lua_pushfstring(L, "no module %s in plugin folder", [name UTF8String]);
    return 2;
  }
  if (luaL_loadbuffer(L, [source UTF8String], source.length,
                      [[@"@" stringByAppendingString:path] UTF8String]) != LUA_OK)
    return lua_error(L);
  if (lua_pcall(L, 0, 1, 0) != LUA_OK) {
    const char *message = lua_tostring(L, -1);
    lua_pop(L, 1);
    lua_pushnil(L);
    lua_pushstring(L, message ?: "module error");
    return 2;
  }
  return 1;
}

static int CDLuaUnsupportedIndex(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  const char *key = lua_tostring(L, 2);
  NSString *path = @"?";
  lua_getfield(L, 1, "__cordz_path");
  if (lua_isstring(L, -1)) path = @(lua_tostring(L, -1));
  lua_pop(L, 1);
  CDNoteUnsupported([NSString stringWithFormat:@"%@.%s", path, key ?: "?"],
                    ctx.plugin.pluginID);
  // Return a callable no-op table so chained calls degrade, not crash.
  lua_newtable(L);
  lua_newtable(L);
  lua_pushstring(L, [[NSString stringWithFormat:@"%@.%s", path, key ?: "?"]
                         UTF8String]);
  lua_setfield(L, -2, "__cordz_path");
  lua_pushcfunction(L, CDLuaUnsupportedIndex);
  lua_setfield(L, -2, "__index");
  lua_pushcclosure(L, [](lua_State *inner) -> int {
    lua_pushnil(inner);
    return 1;
  }, 0);
  lua_setfield(L, -2, "__call");
  lua_setmetatable(L, -2);
  return 1;
}


// ---------------------------------------------------------- compat helpers

static int CDRefFunction(lua_State *L, int index) {
  if (!lua_isfunction(L, index)) return LUA_NOREF;
  lua_pushvalue(L, index);
  return luaL_ref(L, LUA_REGISTRYINDEX);
}
static void CDCallRef(CDPluginContext *ctx, int ref, NSArray *args) {
  if (!ctx || !ctx.state || ref == LUA_NOREF || ctx.stopped) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!ctx.state || ctx.stopped) return;
    lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, ref);
    for (id arg in args) CDPushValue(ctx.state, arg);
    if (lua_pcall(ctx.state, (int)args.count, 0, 0) != LUA_OK) {
      NSLog(@"[Cordz:%@] callback error: %s", ctx.plugin.pluginID,
            lua_tostring(ctx.state, -1) ?: "?");
      lua_pop(ctx.state, 1);
    }
  });
}
static NSString *CDLuaString(lua_State *L, int index) {
  const char *text = lua_tostring(L, index);
  return text ? @(text) : nil;
}
static NSDictionary *CDLuaTable(lua_State *L, int index) {
  id value = lua_type(L, index) == LUA_TTABLE ? CDReadValue(L, index) : nil;
  return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

// ---------------------------------------------------------------- settings

static void CDValuesSet(CDPluginContext *ctx, NSString *key, id value) {
  lua_State *L = ctx.state;
  if (!L) return;
  lua_getfield(L, LUA_REGISTRYINDEX, "cordz.values");
  if (!lua_istable(L, -1)) {
    lua_pop(L, 1);
    lua_newtable(L);
    lua_pushvalue(L, -1);
    lua_setfield(L, LUA_REGISTRYINDEX, "cordz.values");
  }
  CDPushValue(L, value);
  lua_setfield(L, -2, [key UTF8String]);
  lua_pop(L, 1);
}
static void CDFireOnChange(CDPluginContext *ctx, NSString *key) {
  for (NSNumber *ref in ctx.onChange[key] ?: @[])
    CDCallRef(ctx, ref.intValue, @[]);
}
static void CDSettingsDefine(CDPluginContext *ctx, NSString *key, id fallback,
                             NSDictionary *definition) {
  if (!key.length) return;
  if (!ctx.settingsDefs) ctx.settingsDefs = [NSMutableDictionary dictionary];
  NSMutableDictionary *def = [definition mutableCopy]
      ?: [NSMutableDictionary dictionary];
  def[@"key"] = key;
  ctx.settingsDefs[key] = def;
  NSString *storageKey =
      CDStorageKey(ctx, [@"settings." stringByAppendingString:key]);
  id stored = [NSUserDefaults.standardUserDefaults objectForKey:storageKey];
  if (!stored && fallback) {
    stored = fallback;
    [NSUserDefaults.standardUserDefaults setObject:stored forKey:storageKey];
  }
  CDValuesSet(ctx, key, stored);
}
static int CDLuaSettingsOption(lua_State *L) {
  lua_newtable(L);
  lua_pushvalue(L, 1);
  lua_setfield(L, -2, "value");
  lua_pushvalue(L, 2);
  lua_setfield(L, -2, "label");
  return 1;
}
static int CDLuaSettingsDefineGeneric(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"switch";
  NSString *key = CDLuaString(L, 1);
  NSString *title = CDLuaString(L, 2);
  id fallback = nil;
  NSDictionary *opts = @{};
  if ([kind isEqualToString:@"choice"]) {
    fallback = CDReadValue(L, 4);
    opts = CDLuaTable(L, 5);
  } else if ([kind isEqualToString:@"number"]) {
    opts = CDLuaTable(L, 3);
    fallback = opts[@"default"];
  } else if ([kind isEqualToString:@"button"]) {
    int ref = CDRefFunction(L, 3);
    opts = CDLuaTable(L, 4);
    NSMutableDictionary *def = [opts mutableCopy];
    def[@"kind"] = kind;
    def[@"title"] = title ?: key;
    def[@"callbackRef"] = @(ref);
    CDSettingsDefine(ctx, key, nil, def);
    return 0;
  } else {
    fallback = CDReadValue(L, 3);
    if (lua_type(L, 4) == LUA_TTABLE) opts = CDLuaTable(L, 4);
    else if (lua_type(L, 4) == LUA_TSTRING)
      opts = @{@"subtitle" : CDLuaString(L, 4) ?: @""};
  }
  NSMutableDictionary *def = [opts mutableCopy];
  def[@"kind"] = kind;
  def[@"title"] = title ?: key;
  CDSettingsDefine(ctx, key, fallback, def);
  return 0;
}
static int CDLuaSettingsSection(lua_State *L) {
  // Returns a section table whose methods define settings in that section.
  lua_newtable(L);
  const char *kinds[] = {"switch", "choice", "number", "text",
                         "button", "list",   "notice"};
  for (int i = 0; i < 7; i++) {
    lua_pushstring(L, kinds[i]);
    lua_pushcclosure(L, CDLuaSettingsDefineGeneric, 1);
    lua_setfield(L, -2, kinds[i]);
  }
  return 1;
}
static void CDPushSettingsDefine(lua_State *L, const char *kind) {
  lua_pushstring(L, kind);
  lua_pushcclosure(L, CDLuaSettingsDefineGeneric, 1);
}
static int CDLuaSettingsOnChange(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *key = CDLuaString(L, 1);
  int ref = CDRefFunction(L, 2);
  if (!ctx.onChange) ctx.onChange = [NSMutableDictionary dictionary];
  NSMutableArray *refs = ctx.onChange[key] ?: [NSMutableArray array];
  if (ref != LUA_NOREF) [refs addObject:@(ref)];
  ctx.onChange[key] = refs;
  return 0;
}

// -------------------------------------------------------------------- i18n

static NSDictionary *CDLoadI18n(CDAstralPlugin *plugin) {
  NSMutableDictionary *strings = [NSMutableDictionary dictionary];
  NSArray *candidates = @[ @"en-US", @"en-GB", @"en" ];
  for (NSString *locale in candidates) {
    NSString *path = [[plugin.directory
        stringByAppendingPathComponent:@"i18n"]
        stringByAppendingPathComponent:
            [locale stringByAppendingPathExtension:@"toml"]];
    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    if (!text) continue;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
      NSRange eq = [line rangeOfString:@"="];
      if (eq.location == NSNotFound) continue;
      NSString *key = [[line substringToIndex:eq.location]
          stringByTrimmingCharactersInSet:
              NSCharacterSet.whitespaceCharacterSet];
      NSString *value = [[line substringFromIndex:eq.location + 1]
          stringByTrimmingCharactersInSet:
              NSCharacterSet.whitespaceCharacterSet];
      if ([value hasPrefix:@"\""] && [value hasSuffix:@"\""] &&
          value.length > 1) {
        value = [value substringWithRange:
            NSMakeRange(1, value.length - 2)];
        value = [value stringByReplacingOccurrencesOfString:@"\\n"
                                                 withString:@"\n"];
        value = [value stringByReplacingOccurrencesOfString:@"\\\""
                                                 withString:@"\""];
      }
      if (key.length) strings[key] = value;
    }
    if (strings.count) break;
  }
  return strings;
}
static int CDLuaI18nT(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *key = CDLuaString(L, 1) ?: @"";
  NSString *text = ctx.i18n[key] ?: key;
  NSDictionary *vars = CDLuaTable(L, 2);
  for (NSString *name in vars) {
    NSString *value = [vars[name] description];
    text = [text stringByReplacingOccurrencesOfString:
        [NSString stringWithFormat:@"{%@}", name] withString:value];
    text = [text stringByReplacingOccurrencesOfString:
        [NSString stringWithFormat:@"{{%@}}", name] withString:value];
  }
  lua_pushstring(L, [text UTF8String]);
  return 1;
}
static int CDLuaI18nLocale(lua_State *L) {
  lua_pushstring(L, [NSLocale.currentLocale.localeIdentifier UTF8String]);
  return 1;
}
static int CDLuaI18nFold(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  NSString *folded = [text stringByFoldingWithOptions:
      NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch
      locale:NSLocale.currentLocale];
  lua_pushstring(L, [folded.lowercaseString UTF8String]);
  return 1;
}
static int CDLuaI18nDate(lua_State *L) {
  double ms = lua_tonumber(L, 1);
  NSDate *date = ms > 1e11 ? [NSDate dateWithTimeIntervalSince1970:ms / 1000]
                           : [NSDate dateWithTimeIntervalSince1970:ms];
  NSDateFormatter *formatter = [NSDateFormatter new];
  formatter.dateStyle = NSDateFormatterMediumStyle;
  formatter.timeStyle = NSDateFormatterShortStyle;
  lua_pushstring(L, [[formatter stringFromDate:date] UTF8String]);
  return 1;
}
static int CDLuaI18nLanguages(lua_State *L) {
  CDPushValue(L, NSLocale.preferredLanguages);
  return 1;
}
static int CDLuaI18nCompare(lua_State *L) {
  NSString *a = CDLuaString(L, 1) ?: @"";
  NSString *b = CDLuaString(L, 2) ?: @"";
  lua_pushinteger(L, [a localizedCompare:b]);
  return 1;
}

// ------------------------------------------------------- time/text/list/etc

static int CDLuaTimeNowMs(lua_State *L) {
  lua_pushnumber(L, NSDate.date.timeIntervalSince1970 * 1000);
  return 1;
}
static int CDLuaTimeISO(lua_State *L) {
  double ms = lua_tonumber(L, 1);
  NSDate *date = ms > 0 ? [NSDate dateWithTimeIntervalSince1970:
                              ms > 1e11 ? ms / 1000 : ms]
                        : NSDate.date;
  NSISO8601DateFormatter *formatter = [NSISO8601DateFormatter new];
  lua_pushstring(L, [[formatter stringFromDate:date] UTF8String]);
  return 1;
}
static int CDLuaTimeParse(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  NSISO8601DateFormatter *formatter = [NSISO8601DateFormatter new];
  formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime |
                            NSISO8601DateFormatWithFractionalSeconds;
  NSDate *date = [formatter dateFromString:text];
  if (!date) {
    formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    date = [formatter dateFromString:text];
  }
  if (date) lua_pushnumber(L, date.timeIntervalSince1970 * 1000);
  else lua_pushnil(L);
  return 1;
}
static int CDLuaTimeCancel(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSInteger timerID = lua_tointeger(L, 1);
  if (timerID > 0 && timerID <= (NSInteger)ctx.timers.count)
    [ctx.timers[timerID - 1] invalidate];
  return 0;
}
static int CDLuaSleep(lua_State *L) {
  double ms = lua_tonumber(L, 1);
  if (lua_isyieldable(L)) {
    CDPluginContext *ctx = CDContext(L);
    NSTimer *timer = [NSTimer
        scheduledTimerWithTimeInterval:MAX(ms, 1) / 1000.0 repeats:NO
                                 block:^(__unused NSTimer *t) {
      if (ctx.state && !ctx.stopped) {
        int results = 0;
        lua_resume(ctx.state, NULL, 0, &results);
      }
    }];
    [ctx.timers addObject:timer];
    return lua_yield(L, 0);
  }
  [NSThread sleepForTimeInterval:MIN(MAX(ms, 0), 250) / 1000.0];
  return 0;
}
static int CDLuaAsync(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  int ref = CDRefFunction(L, 1);
  // Run on a fresh coroutine so astral.sleep can yield inside it.
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!ctx.state || ctx.stopped || ref == LUA_NOREF) return;
    lua_State *thread = lua_newthread(ctx.state);
    lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, ref);
    lua_xmove(ctx.state, thread, 1);
    int results = 0;
    if (lua_resume(thread, NULL, 0, &results) != LUA_OK &&
        lua_type(thread, -1) == LUA_TSTRING)
      NSLog(@"[Cordz:%@] async error: %s", ctx.plugin.pluginID,
            lua_tostring(thread, -1));
    lua_pop(ctx.state, 1);
  });
  return 0;
}
static int CDLuaTextTruncate(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  NSInteger limit = lua_tointeger(L, 2);
  NSString *suffix = CDLuaString(L, 3) ?: @"...";
  if (limit > 0 && (NSInteger)text.length > limit)
    text = [[text substringToIndex:MAX(limit - (NSInteger)suffix.length, 0)]
        stringByAppendingString:suffix];
  lua_pushstring(L, [text UTF8String]);
  return 1;
}
static int CDLuaTextLength(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  __block NSUInteger count = 0;
  [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                           options:NSStringEnumerationByComposedCharacterSequences
                        usingBlock:^(NSString *sub, NSRange r, NSRange e,
                                     BOOL *stop) { count++; }];
  lua_pushinteger(L, (lua_Integer)count);
  return 1;
}
static int CDLuaTextGraphemes(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  NSMutableArray *parts = [NSMutableArray array];
  [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                           options:NSStringEnumerationByComposedCharacterSequences
                        usingBlock:^(NSString *sub, NSRange r, NSRange e,
                                     BOOL *stop) { [parts addObject:sub]; }];
  CDPushValue(L, parts);
  return 1;
}
static int CDLuaListFind(lua_State *L) {
  // list.find(list, value|fn) -> index or nil
  if (lua_type(L, 1) != LUA_TTABLE) { lua_pushnil(L); return 1; }
  lua_Integer count = luaL_len(L, 1);
  for (lua_Integer i = 1; i <= count; i++) {
    lua_rawgeti(L, 1, i);
    BOOL match = NO;
    if (lua_isfunction(L, 2)) {
      lua_pushvalue(L, 2);
      lua_pushvalue(L, -2);
      if (lua_pcall(L, 1, 1, 0) == LUA_OK) match = lua_toboolean(L, -1);
      lua_pop(L, 1);
    } else {
      match = lua_compare(L, -1, 2, LUA_OPEQ) != 0;
    }
    lua_pop(L, 1);
    if (match) { lua_pushinteger(L, i); return 1; }
  }
  lua_pushnil(L);
  return 1;
}
static int CDLuaListPushUnique(lua_State *L) {
  if (lua_type(L, 1) != LUA_TTABLE) return 0;
  lua_Integer count = luaL_len(L, 1);
  for (lua_Integer i = 1; i <= count; i++) {
    lua_rawgeti(L, 1, i);
    BOOL same = lua_compare(L, -1, 2, LUA_OPEQ) != 0;
    lua_pop(L, 1);
    if (same) return 0;
  }
  lua_pushvalue(L, 2);
  lua_rawseti(L, 1, count + 1);
  return 0;
}
static int CDLuaNamesMake(lua_State *L) {
  NSString *name = CDLuaString(L, 1) ?: @"";
  NSString *suffix = CDLuaString(L, 2) ?: @"";
  lua_pushstring(L, [[NSString stringWithFormat:@"%@:%@", name, suffix]
                        UTF8String]);
  return 1;
}
static int CDLuaNamesRead(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  NSRange colon = [text rangeOfString:@":"];
  if (colon.location == NSNotFound) {
    lua_pushstring(L, [text UTF8String]);
    lua_pushnil(L);
  } else {
    lua_pushstring(L, [[text substringToIndex:colon.location] UTF8String]);
    lua_pushstring(L, [[text substringFromIndex:colon.location + 1]
                          UTF8String]);
  }
  return 2;
}
static int CDLuaSnowflakeTimestamp(lua_State *L) {
  NSDate *date = CDDateFromSnowflake(CDLuaString(L, 1) ?: @"");
  if (date) lua_pushnumber(L, date.timeIntervalSince1970 * 1000);
  else lua_pushnil(L);
  return 1;
}
static int CDLuaSnowflakeFromTime(lua_State *L) {
  double ms = lua_tonumber(L, 1);
  long long value = ((long long)ms - 1420070400000LL) << 22;
  lua_pushstring(L, [[NSString stringWithFormat:@"%lld", value] UTF8String]);
  return 1;
}
static int CDLuaBase64Encode(lua_State *L) {
  size_t length = 0;
  const char *bytes = lua_tolstring(L, 1, &length);
  NSData *data = [NSData dataWithBytes:bytes ?: "" length:length];
  lua_pushstring(L, [[data base64EncodedStringWithOptions:0] UTF8String]);
  return 1;
}
static int CDLuaBase64Decode(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  NSData *data = [[NSData alloc] initWithBase64EncodedString:text options:0];
  if (data) lua_pushlstring(L, (const char *)data.bytes, data.length);
  else lua_pushnil(L);
  return 1;
}
static int CDLuaJSONARRAY(lua_State *L) {
  lua_pushvalue(L, 1);
  return 1;
}
static int CDLuaFlagsAny(lua_State *L) {
  long long flags = lua_tointeger(L, 1);
  for (int i = 2; i <= lua_gettop(L); i++)
    if (flags & lua_tointeger(L, i)) { lua_pushboolean(L, 1); return 1; }
  lua_pushboolean(L, 0);
  return 1;
}
static int CDLuaFlagsWith(lua_State *L) {
  long long flags = lua_tointeger(L, 1);
  for (int i = 2; i <= lua_gettop(L); i++) flags |= lua_tointeger(L, i);
  lua_pushinteger(L, flags);
  return 1;
}
static int CDLuaPermissionsAny(lua_State *L) {
  // granted may be a bitfield number/string or a table of permission names.
  unsigned long long granted = 0;
  if (lua_type(L, 1) == LUA_TSTRING)
    granted = strtoull(lua_tostring(L, 1) ?: "0", NULL, 10);
  else if (lua_type(L, 1) == LUA_TNUMBER)
    granted = (unsigned long long)lua_tonumber(L, 1);
  else if (lua_type(L, 1) == LUA_TTABLE) {
    NSDictionary *table = CDLuaTable(L, 1);
    granted = strtoull([table[@"permissions"] description].UTF8String ?: "0",
                       NULL, 10);
  }
  if (granted & 0x8ULL) { lua_pushboolean(L, 1); return 1; }
  for (int i = 2; i <= lua_gettop(L); i++) {
    unsigned long long bit = (unsigned long long)lua_tonumber(L, i);
    if (bit && (granted & bit)) { lua_pushboolean(L, 1); return 1; }
  }
  lua_pushboolean(L, 0);
  return 1;
}
static int CDLuaColorFrom(lua_State *L) {
  // Color.from("#ff6fb5") / Color.rgb(r,g,b) / Color.argb(a,r,g,b)
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"from";
  unsigned int value = 0;
  if ([kind isEqualToString:@"rgb"]) {
    value = ((unsigned)lua_tointeger(L, 1) << 16) |
            ((unsigned)lua_tointeger(L, 2) << 8) |
            (unsigned)lua_tointeger(L, 3);
  } else if ([kind isEqualToString:@"argb"]) {
    value = ((unsigned)lua_tointeger(L, 2) << 16) |
            ((unsigned)lua_tointeger(L, 3) << 8) |
            (unsigned)lua_tointeger(L, 4);
  } else {
    NSString *hex = [(CDLuaString(L, 1) ?: @"")
        stringByReplacingOccurrencesOfString:@"#" withString:@""];
    [[NSScanner scannerWithString:hex] scanHexInt:&value];
  }
  lua_pushinteger(L, value);
  return 1;
}
static int CDLuaNodeConstructor(lua_State *L) {
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"View";
  lua_newtable(L);
  lua_pushstring(L, [kind UTF8String]);
  lua_setfield(L, -2, "type");
  if (lua_type(L, 1) == LUA_TTABLE) {
    lua_pushnil(L);
    while (lua_next(L, 1) != 0) {
      lua_pushvalue(L, -2);
      lua_insert(L, -2);
      lua_settable(L, -4);
    }
  } else if (lua_type(L, 1) == LUA_TSTRING) {
    lua_pushvalue(L, 1);
    lua_setfield(L, -2, "text");
  }
  return 1;
}

// -------------------------------------------------------------------- cache

@interface CDLRUBox : NSObject
@property (nonatomic) NSInteger capacity;
@property (nonatomic, strong) NSMutableDictionary *values;
@property (nonatomic, strong) NSMutableArray *order;
@end
@implementation CDLRUBox
@end

static CDLRUBox *CDLRUFromUpvalue(lua_State *L) {
  return (__bridge CDLRUBox *)lua_touserdata(L, lua_upvalueindex(1));
}
static int CDLuaLRUGet(lua_State *L) {
  CDLRUBox *box = CDLRUFromUpvalue(L);
  NSString *key = [CDReadValue(L, 2) description] ?: @"";
  CDPushValue(L, box.values[key]);
  return 1;
}
static int CDLuaLRUSet(lua_State *L) {
  CDLRUBox *box = CDLRUFromUpvalue(L);
  NSString *key = [CDReadValue(L, 2) description] ?: @"";
  id value = CDReadValue(L, 3);
  if (value) {
    box.values[key] = value;
    [box.order removeObject:key];
    [box.order addObject:key];
    while (box.capacity > 0 &&
           (NSInteger)box.order.count > box.capacity) {
      [box.values removeObjectForKey:box.order.firstObject];
      [box.order removeObjectAtIndex:0];
    }
  } else {
    [box.values removeObjectForKey:key];
    [box.order removeObject:key];
  }
  return 0;
}
static int CDLuaLRUHas(lua_State *L) {
  CDLRUBox *box = CDLRUFromUpvalue(L);
  NSString *key = [CDReadValue(L, 2) description] ?: @"";
  lua_pushboolean(L, box.values[key] != nil);
  return 1;
}
static int CDLuaLRUDelete(lua_State *L) {
  CDLRUBox *box = CDLRUFromUpvalue(L);
  NSString *key = [CDReadValue(L, 2) description] ?: @"";
  [box.values removeObjectForKey:key];
  [box.order removeObject:key];
  return 0;
}
static void CDPushLRU(lua_State *L, CDLRUBox *box) {
  lua_newtable(L);
  struct { const char *name; lua_CFunction fn; } methods[] = {
      {"get", CDLuaLRUGet}, {"set", CDLuaLRUSet},
      {"has", CDLuaLRUHas}, {"delete", CDLuaLRUDelete}};
  for (int i = 0; i < 4; i++) {
    lua_pushlightuserdata(L, (__bridge void *)box);
    lua_pushcclosure(L, methods[i].fn, 1);
    lua_setfield(L, -2, methods[i].name);
  }
  // Keep the box alive for the plugin's lifetime via the registry.
  static NSMutableArray *boxes;
  if (!boxes) boxes = [NSMutableArray array];
  [boxes addObject:box];
}
static int CDLuaCacheLRU(lua_State *L) {
  CDLRUBox *box = [CDLRUBox new];
  box.capacity = lua_tointeger(L, 1);
  box.values = [NSMutableDictionary dictionary];
  box.order = [NSMutableArray array];
  CDPushLRU(L, box);
  return 1;
}
static int CDLuaCacheLookup(lua_State *L) {
  // lookup({load=fn(keys,done), ready=fn, capacity=n}) -> {get(key)}
  // get returns the cached value or nil and schedules load([key], done);
  // done({[key]=value}) fills the cache and fires ready.
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  (void)spec;
  int loadRef = LUA_NOREF;
  int readyRef = LUA_NOREF;
  if (lua_type(L, 1) == LUA_TTABLE) {
    lua_getfield(L, 1, "load");
    loadRef = CDRefFunction(L, -1);
    lua_pop(L, 1);
    lua_getfield(L, 1, "ready");
    readyRef = CDRefFunction(L, -1);
    lua_pop(L, 1);
  }
  CDLRUBox *box = [CDLRUBox new];
  box.capacity = 512;
  box.values = [NSMutableDictionary dictionary];
  box.order = [NSMutableArray array];
  NSMutableSet *pending = [NSMutableSet set];
  lua_newtable(L);
  lua_pushlightuserdata(L, (__bridge void *)box);
  lua_pushinteger(L, loadRef);
  lua_pushinteger(L, readyRef);
  lua_pushlightuserdata(L, (__bridge void *)pending);
  lua_pushlightuserdata(L, (__bridge void *)ctx);
  lua_pushcclosure(L, [](lua_State *inner) -> int {
    CDLRUBox *innerBox =
        (__bridge CDLRUBox *)lua_touserdata(inner, lua_upvalueindex(1));
    int load = (int)lua_tointeger(inner, lua_upvalueindex(2));
    int ready = (int)lua_tointeger(inner, lua_upvalueindex(3));
    NSMutableSet *pendingSet =
        (__bridge NSMutableSet *)lua_touserdata(inner, lua_upvalueindex(4));
    CDPluginContext *innerCtx =
        (__bridge CDPluginContext *)lua_touserdata(inner, lua_upvalueindex(5));
    NSString *key = [CDReadValue(inner, 2) description] ?: @"";
    id hit = innerBox.values[key];
    if (hit) {
      CDPushValue(inner, hit);
      return 1;
    }
    if (load != LUA_NOREF && ![pendingSet containsObject:key]) {
      [pendingSet addObject:key];
      // done(results) callback handed to load.
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!innerCtx.state || innerCtx.stopped) return;
        lua_State *state = innerCtx.state;
        lua_rawgeti(state, LUA_REGISTRYINDEX, load);
        lua_newtable(state);
        lua_pushstring(state, [key UTF8String]);
        lua_rawseti(state, -2, 1);
        lua_pushlightuserdata(state, (__bridge void *)innerBox);
        lua_pushlightuserdata(state, (__bridge void *)pendingSet);
        lua_pushinteger(state, ready);
        lua_pushlightuserdata(state, (__bridge void *)innerCtx);
        lua_pushcclosure(state, [](lua_State *doneState) -> int {
          CDLRUBox *doneBox = (__bridge CDLRUBox *)
              lua_touserdata(doneState, lua_upvalueindex(1));
          NSMutableSet *donePending = (__bridge NSMutableSet *)
              lua_touserdata(doneState, lua_upvalueindex(2));
          int readyRef2 = (int)lua_tointeger(doneState, lua_upvalueindex(3));
          CDPluginContext *doneCtx = (__bridge CDPluginContext *)
              lua_touserdata(doneState, lua_upvalueindex(4));
          NSDictionary *results = CDLuaTable(doneState, 1);
          for (NSString *resultKey in results) {
            doneBox.values[resultKey] = results[resultKey];
            [donePending removeObject:resultKey];
          }
          if (readyRef2 != LUA_NOREF)
            CDCallRef(doneCtx, readyRef2, @[]);
          CDModsApply();
          return 0;
        }, 4);
        if (lua_pcall(state, 2, 0, 0) != LUA_OK) {
          NSLog(@"[Cordz:%@] cache load error: %s",
                innerCtx.plugin.pluginID, lua_tostring(state, -1) ?: "?");
          lua_pop(state, 1);
          [pendingSet removeObject:key];
        }
      });
    }
    lua_pushnil(inner);
    return 1;
  }, 5);
  lua_setfield(L, -2, "get");
  static NSMutableArray *lookupBoxes;
  if (!lookupBoxes) lookupBoxes = [NSMutableArray array];
  [lookupBoxes addObject:box];
  [lookupBoxes addObject:pending];
  return 1;
}

// ----------------------------------------------------------------- discord

static int CDLuaDiscordMe(lua_State *L) {
  NSDictionary *me = CDCacheMe();
  if (me[@"id"]) lua_pushstring(L, [me[@"id"] description].UTF8String);
  else lua_pushnil(L);
  return 1;
}
static int CDLuaDiscordLookup(lua_State *L) {
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"";
  NSString *first = CDLuaString(L, 1);
  NSString *second = CDLuaString(L, 2);
  id result = nil;
  if ([kind isEqualToString:@"user"]) result = CDCacheUser(first);
  else if ([kind isEqualToString:@"guild"]) result = CDCacheGuild(first);
  else if ([kind isEqualToString:@"guilds"]) result = CDCacheGuilds();
  else if ([kind isEqualToString:@"channel_guild"])
    result = CDCacheChannelGuild(first);
  else if ([kind isEqualToString:@"member"])
    result = CDCacheMember(first, second);
  else if ([kind isEqualToString:@"message"] ||
           [kind isEqualToString:@"raw_message"])
    result = CDCacheMessage(first, second);
  else if ([kind isEqualToString:@"channel"])
    result = CDCacheChannel(first);
  else if ([kind isEqualToString:@"relationship"])
    for (NSDictionary *rel in CDCacheRelationships())
      if ([rel[@"id"] isEqual:first] || [rel[@"user"][@"id"] isEqual:first])
        result = rel;
  else if ([kind isEqualToString:@"muted"])
    result = @(CDCacheIsMuted(first, nil));
  else if ([kind isEqualToString:@"ignored"])
    result = @(CDCacheIsIgnored(first));
  else if ([kind isEqualToString:@"nickname"])
    result = CDCacheMember(first, second)[@"nick"];
  else if ([kind isEqualToString:@"readable"])
    result = @(CDCacheChannel(first) != nil);
  else if ([kind isEqualToString:@"emoji"]) {
    for (NSDictionary *guild in CDCacheGuilds())
      for (NSDictionary *emoji in guild[@"emojis"] ?: @[])
        if ([emoji[@"id"] isEqual:first]) result = emoji;
  } else if ([kind isEqualToString:@"emoji_named"]) {
    for (NSDictionary *guild in CDCacheGuilds())
      for (NSDictionary *emoji in guild[@"emojis"] ?: @[])
        if ([emoji[@"name"] isEqual:first]) result = emoji;
  } else if ([kind isEqualToString:@"sticker"]) {
    for (NSDictionary *guild in CDCacheGuilds())
      for (NSDictionary *sticker in guild[@"stickers"] ?: @[])
        if ([sticker[@"id"] isEqual:first]) result = sticker;
  } else if ([kind isEqualToString:@"permissions"]) {
    result = @(CDHasPermissionBits(first, second, 0)
                   ? strtoull([CDCacheMember(first, second)[@"permissions"]
                                  description].UTF8String ?: "0", NULL, 10)
                   : 0);
    // Compute properly from roles:
    NSDictionary *guild = CDCacheGuild(first);
    NSDictionary *member = CDCacheMember(first, second);
    unsigned long long bits = 0;
    if ([guild[@"owner_id"] isEqual:second]) bits = ~0ULL >> 13;
    for (NSDictionary *role in guild[@"roles"] ?: @[]) {
      if ([role[@"id"] isEqual:first] ||
          [member[@"roles"] containsObject:role[@"id"]])
        bits |= strtoull([role[@"permissions"] description].UTF8String
                             ?: "0", NULL, 10);
    }
    result = @((double)bits);
  }
  CDPushValue(L, result);
  return 1;
}
static int CDLuaDiscordAvatarURL(lua_State *L) {
  NSDictionary *user = CDLuaTable(L, 1);
  NSDictionary *opts = CDLuaTable(L, 2);
  NSString *userID = [user[@"id"] description];
  NSString *avatar = user[@"avatar"];
  NSInteger size = [opts[@"size"] integerValue] ?: 128;
  NSString *url = nil;
  if (userID.length && [avatar isKindOfClass:NSString.class])
    url = [NSString stringWithFormat:
        @"https://cdn.discordapp.com/avatars/%@/%@.%@?size=%ld",
        userID, avatar,
        [avatar hasPrefix:@"a_"] ? @"gif" : @"png", (long)size];
  if (url) lua_pushstring(L, [url UTF8String]);
  else lua_pushnil(L);
  return 1;
}
static int CDLuaDiscordImageURL(lua_State *L) {
  NSString *path = CDLuaString(L, 1) ?: @"";
  if ([path hasPrefix:@"http"]) lua_pushstring(L, [path UTF8String]);
  else lua_pushstring(L, [[@"https://cdn.discordapp.com/" 
      stringByAppendingString:path] UTF8String]);
  return 1;
}
static int CDLuaDiscordRequest(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  if (!CDHasPermission(ctx, @"discord.api")) {
    CDNoteUnsupported(ctx, @"discord.request (permission not declared)");
    return 0;
  }
  NSDictionary *spec = CDLuaTable(L, 1);
  int ref = CDRefFunction(L, 2);
  NSDictionary *body = [spec[@"body"] isKindOfClass:NSDictionary.class]
      ? spec[@"body"] : nil;
  CDDiscordAPIRequest(spec[@"method"] ?: @"GET", spec[@"path"] ?: @"", body,
      ^(id json, NSString *error) {
    NSString *bodyText = @"";
    if (json) {
      NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0
                                                       error:nil];
      if (data)
        bodyText = [[NSString alloc] initWithData:data
                                         encoding:NSUTF8StringEncoding];
    }
    CDCallRef(ctx, ref, @[ @{
      @"ok" : @(error == nil), @"status" : @(error ? 0 : 200),
      @"body" : bodyText ?: @"", @"json" : json ?: [NSNull null],
      @"error" : error ?: [NSNull null]
    } ]);
  });
  return 0;
}
static int CDLuaDiscordFetch(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *kind = CDLuaString(L, 1) ?: @"";
  id spec = CDReadValue(L, 2);
  int ref = CDRefFunction(L, 3);
  NSString *path = nil;
  if ([kind isEqualToString:@"message"] &&
      [spec isKindOfClass:NSDictionary.class])
    path = [NSString stringWithFormat:@"/channels/%@/messages/%@",
        spec[@"channel_id"], spec[@"message_id"]];
  else if ([kind isEqualToString:@"channel"])
    path = [NSString stringWithFormat:@"/channels/%@", spec];
  else if ([kind isEqualToString:@"user"])
    path = [NSString stringWithFormat:@"/users/%@", spec];
  else if ([kind isEqualToString:@"guild"])
    path = [NSString stringWithFormat:@"/guilds/%@", spec];
  else if ([kind isEqualToString:@"me"])
    path = @"/users/@me";
  if (!path) {
    CDNoteUnsupported(ctx, [@"discord.fetch " stringByAppendingString:kind]);
    CDCallRef(ctx, ref, @[ [NSNull null],
        [@"unsupported fetch kind " stringByAppendingString:kind] ]);
    return 0;
  }
  CDDiscordAPIRequest(@"GET", path, nil, ^(id json, NSString *error) {
    CDCallRef(ctx, ref, @[ json ?: [NSNull null], error ?: [NSNull null] ]);
  });
  return 0;
}
static int CDLuaDiscordStoredScan(lua_State *L) {
  NSString *collection = CDLuaString(L, 1) ?: @"";
  NSString *guildID = CDLuaString(L, 2);
  NSInteger limit = lua_tointeger(L, 3) ?: 500;
  NSMutableArray *rows = [NSMutableArray array];
  NSArray *source = nil;
  if ([collection isEqualToString:@"guilds"]) source = CDCacheGuilds();
  else if ([collection isEqualToString:@"channels"]) {
    NSMutableArray *channels = [NSMutableArray array];
    for (NSDictionary *guild in CDCacheGuilds())
      if (!guildID || [guild[@"id"] isEqual:guildID])
        [channels addObjectsFromArray:guild[@"channels"] ?: @[]];
    source = channels;
  } else if ([collection isEqualToString:@"users"]) {
    source = @[];
  }
  for (NSDictionary *item in source ?: @[]) {
    if ((NSInteger)rows.count >= limit) break;
    [rows addObject:@{@"key" : item[@"id"] ?: @"", @"value" : item}];
  }
  CDPushValue(L, rows);
  return 1;
}
static int CDLuaDiscordStored(lua_State *L) {
  lua_pushnil(L);
  return 1;
}
static int CDLuaDiscordSyncedSettings(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"discord.synced_settings (protobuf settings)");
  int ref = CDRefFunction(L, 2);
  if (ref != LUA_NOREF) CDCallRef(ctx, ref, @[ [NSNull null] ]);
  return 0;
}
static int CDLuaDiscordChangeSynced(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"discord.change_synced_settings (protobuf)");
  int ref = CDRefFunction(L, 2);
  if (ref != LUA_NOREF) CDCallRef(ctx, ref, @[ @{} ]);
  return 0;
}
static int CDLuaDiscordOverrideSetting(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *path = CDLuaString(L, 1) ?: @"";
  id value = CDReadValue(L, 2);
  [NSUserDefaults.standardUserDefaults
      setObject:value ?: [NSNull null]
         forKey:CDStorageKey(ctx, [@"override." stringByAppendingString:path])];
  CDNoteUnsupported(ctx, @"discord.override_setting (stored locally only)");
  return 0;
}
static int CDLuaDiscordClearSetting(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *path = CDLuaString(L, 1) ?: @"";
  [NSUserDefaults.standardUserDefaults
      removeObjectForKey:CDStorageKey(ctx,
          [@"override." stringByAppendingString:path])];
  return 0;
}
static int CDLuaDiscordMentionsMe(lua_State *L) {
  NSDictionary *message = CDLuaTable(L, 1);
  NSString *me = CDCacheMe()[@"id"];
  BOOL found = [message[@"mention_everyone"] boolValue];
  for (NSDictionary *user in message[@"mentions"] ?: @[])
    if ([user[@"id"] isEqual:me]) found = YES;
  lua_pushboolean(L, found);
  return 1;
}
static int CDLuaDiscordReadState(lua_State *L) {
  lua_pushnil(L);
  return 1;
}

// ---------------------------------------------------------------------- ui

static NSString *CDNodeText(id node) {
  if ([node isKindOfClass:NSString.class]) return node;
  if (![node isKindOfClass:NSDictionary.class]) return nil;
  NSDictionary *dict = node;
  if ([dict[@"text"] isKindOfClass:NSString.class]) return dict[@"text"];
  if ([dict[@"label"] isKindOfClass:NSString.class]) return dict[@"label"];
  if ([dict[@"title"] isKindOfClass:NSString.class]) return dict[@"title"];
  for (id child in dict[@"children"] ?: @[]) {
    NSString *text = CDNodeText(child);
    if (text.length) return text;
  }
  return nil;
}
static void CDRefreshInserts(CDPluginContext *ctx) {
  if (!ctx.state || ctx.stopped) return;
  NSInteger index = 0;
  for (NSDictionary *insert in ctx.inserts ?: @[]) {
    int ref = [insert[@"buildRef"] intValue];
    if (ref == LUA_NOREF) continue;
    lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, ref);
    if (lua_pcall(ctx.state, 0, 1, 0) != LUA_OK) {
      lua_pop(ctx.state, 1);
      continue;
    }
    id node = CDReadValue(ctx.state, -1);
    lua_pop(ctx.state, 1);
    NSString *text = CDNodeText(node);
    NSString *pillID = [NSString stringWithFormat:@"astral.%@.%@",
        ctx.plugin.pluginID, insert[@"id"] ?: @(index)];
    if (text.length && CDModKeyWindow())
      CDOverlayPill(CDModKeyWindow(), pillID, text, nil);
    else
      CDRemoveOverlays(pillID);
    index++;
  }
}
static int CDLuaUIInsert(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  int buildRef = CDRefFunction(L, 2);
  int tapRef = CDRefFunction(L, 3);
  if (!ctx.inserts) ctx.inserts = [NSMutableArray array];
  [ctx.inserts addObject:@{
    @"id" : spec[@"id"] ?: [NSUUID UUID].UUIDString,
    @"path" : spec[@"path"] ?: @"",
    @"buildRef" : @(buildRef), @"tapRef" : @(tapRef)
  }];
  CDNoteUnsupported(ctx, @"ui.insert (rendered as Cordz pill, partial)");
  CDRefreshInserts(ctx);
  return 0;
}
static int CDLuaUIPatch(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  if (lua_isfunction(L, 2)) {
    int ref = CDRefFunction(L, 2);
    // Hand the patcher an empty node; shape-guarded plugins no-op on it.
    CDCallRef(ctx, ref, @[ @{@"key" : @"", @"type" : @"View",
                             @"children" : @[]} ]);
  }
  CDNoteUnsupported(ctx, @"ui.patch (Phoenix node patching, partial)");
  return 0;
}
static int CDLuaUINode(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *nodeID = CDLuaString(L, 1) ?: @"";
  for (NSDictionary *insert in ctx.inserts ?: @[])
    if ([insert[@"id"] isEqual:nodeID]) {
      CDPushValue(L, @{@"key" : nodeID, @"type" : @"View"});
      return 1;
    }
  lua_pushnil(L);
  return 1;
}
static int CDLuaUIRefresh(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDRefreshInserts(ctx);
  CDModsApply();
  return 0;
}
static int CDLuaUIPress(lua_State *L) {
  NSString *target = CDLuaString(L, 1) ?: @"";
  NSString *tail = [target componentsSeparatedByString:@":"].lastObject;
  __block BOOL pressed = NO;
  CDModWalkViews(CDModKeyWindow(), 0, ^(UIView *view) {
    if (pressed || ![view isKindOfClass:UIControl.class]) return;
    NSString *label = view.accessibilityLabel ?: @"";
    if ([label containsString:tail] || [label containsString:target]) {
      [(UIControl *)view sendActionsForControlEvents:
          UIControlEventTouchUpInside];
      pressed = YES;
    }
  });
  lua_pushboolean(L, pressed);
  return 1;
}
static int CDLuaUIOpen(lua_State *L) {
  NSString *url = CDLuaString(L, 1) ?: @"";
  NSURL *parsed = [NSURL URLWithString:url];
  if (parsed)
    [UIApplication.sharedApplication openURL:parsed options:@{}
                           completionHandler:nil];
  lua_pushboolean(L, parsed != nil);
  return 1;
}
static int CDLuaUICopy(lua_State *L) {
  CDCopyToPasteboard(CDLuaString(L, 1) ?: @"");
  return 0;
}
static int CDLuaUIComposerText(lua_State *L) {
  lua_pushstring(L, [CDComposerText() UTF8String]);
  return 1;
}
static int CDLuaUIInsertText(lua_State *L) {
  CDComposerInsertText(CDLuaString(L, 1) ?: @"");
  return 0;
}
static int CDLuaUIFocusComposer(lua_State *L) {
  CDComposerFocus();
  return 0;
}
static int CDLuaUIComposerChannel(lua_State *L) {
  NSString *channel = CDCacheCurrentChannelID();
  if (channel) lua_pushstring(L, [channel UTF8String]);
  else lua_pushnil(L);
  return 1;
}
static int CDLuaUISheet(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  int ref = CDRefFunction(L, 2);
  NSMutableArray *lines = [NSMutableArray array];
  NSMutableArray *actions = [NSMutableArray array];
  for (id item in spec[@"items"] ?: @[]) {
    NSString *text = CDNodeText(item);
    if (text.length) [lines addObject:text];
    if ([item isKindOfClass:NSDictionary.class]) {
      for (id child in item[@"children"] ?: @[]) {
        if ([child isKindOfClass:NSDictionary.class] && child[@"action"])
          [actions addObject:child];
      }
      if (item[@"action"]) [actions addObject:item];
    }
  }
  NSString *body = [lines componentsJoinedByString:@"\n"];
  if (!actions.count) {
    CDShowInfoSheet(spec[@"title"] ?: ctx.plugin.name, body);
    if (ref != LUA_NOREF) CDCallRef(ctx, ref, @[ @"dismiss" ]);
  } else {
    NSMutableArray *titles = [NSMutableArray array];
    for (NSDictionary *action in actions)
      [titles addObject:action[@"label"] ?: action[@"text"] ?:
          action[@"action"]];
    CDShowActionSheet(body.length
        ? [NSString stringWithFormat:@"%@\n%@", spec[@"title"] ?: ctx.plugin.name, body]
        : spec[@"title"] ?: ctx.plugin.name, titles,
        ^(NSInteger picked) {
      if (picked >= 0 && picked < (NSInteger)actions.count)
        CDCallRef(ctx, ref, @[ actions[picked][@"action"] ?: @"" ]);
      else
        CDCallRef(ctx, ref, @[ @"dismiss" ]);
    });
  }
  lua_pushinteger(L, 1);
  return 1;
}
static int CDLuaUIConfirm(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  int ref = CDRefFunction(L, 2);
  NSString *title = spec[@"title"] ?: CDLuaString(L, 1) ?: ctx.plugin.name;
  NSString *body = spec[@"message"] ?: spec[@"body"] ?: @"";
  CDShowActionSheet(body.length
      ? [NSString stringWithFormat:@"%@\n%@", title, body] : title,
      @[ @"Confirm", @"Cancel" ],
      ^(NSInteger picked) {
    CDCallRef(ctx, ref, @[ @(picked == 0) ]);
  });
  return 0;
}
static int CDLuaUIAlert(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  CDShowInfoSheet(spec[@"title"] ?: CDLuaString(L, 1) ?: ctx.plugin.name,
                  spec[@"message"] ?: spec[@"body"] ?: CDLuaString(L, 2)
                      ?: @"");
  return 0;
}
static int CDLuaUIMessageAction(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  int ref = CDRefFunction(L, 2);
  if (!ctx.messageActions) ctx.messageActions = [NSMutableArray array];
  [ctx.messageActions addObject:@{
    @"id" : spec[@"id"] ?: [NSUUID UUID].UUIDString,
    @"label" : spec[@"label"] ?: spec[@"title"] ?: @"Plugin action",
    @"callbackRef" : @(ref)
  }];
  return 0;
}
static int CDLuaUIMenuAction(lua_State *L) { return CDLuaUIMessageAction(L); }
static int CDLuaUIComposerButton(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  int ref = CDRefFunction(L, 2);
  NSString *label = spec[@"label"] ?: spec[@"title"] ?: ctx.plugin.name;
  if (CDModKeyWindow())
    CDOverlayPill(CDModKeyWindow(),
        [@"astral.button." stringByAppendingString:ctx.plugin.pluginID],
        label, nil);
  if (!ctx.composerButtons) ctx.composerButtons = [NSMutableArray array];
  [ctx.composerButtons addObject:@{@"label" : label,
                                   @"callbackRef" : @(ref)}];
  CDNoteUnsupported(ctx, @"ui.composer_button (pill only, partial)");
  return 0;
}
static int CDLuaUIToast(lua_State *L) {
  NSString *title = CDLuaString(L, 1) ?: @"";
  NSString *body = CDLuaString(L, 2);
  CDShowToast(body.length ? [NSString stringWithFormat:@"%@\n%@", title, body]
                          : title);
  return 0;
}
static int CDLuaUINotify(lua_State *L) { return CDLuaUIToast(L); }
static int CDLuaUIHaptic(lua_State *L) {
  UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc]
      initWithStyle:UIImpactFeedbackStyleLight];
  [generator impactOccurred];
  return 0;
}
static int CDLuaUIDismiss(lua_State *L) {
  UIViewController *top = CDModTopViewController();
  if (top.presentingViewController)
    [top dismissViewControllerAnimated:YES completion:nil];
  return 0;
}
static int CDLuaUITheme(lua_State *L) {
  CDPushValue(L, @{@"accent" : @0xff6fb5, @"dark" : @YES});
  return 1;
}
static int CDLuaUITextWidth(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  double size = lua_tonumber(L, 2) ?: 15;
  UIFont *font = [UIFont systemFontOfSize:size];
  lua_pushnumber(L, [text sizeWithAttributes:@{NSFontAttributeName : font}]
                        .width);
  return 1;
}
static int CDLuaUILastMessage(lua_State *L) {
  lua_pushnil(L);
  return 1;
}
static int CDLuaUIBoolFalse(lua_State *L) {
  lua_pushboolean(L, 0);
  return 1;
}
static int CDLuaUINoopNote(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *name = CDLuaString(L, lua_upvalueindex(1)) ?: @"ui";
  CDNoteUnsupported(ctx, name);
  return 0;
}
static int CDLuaUIShareFile(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *name = CDLuaString(L, 1) ?: @"file";
  size_t length = 0;
  const char *bytes = lua_tolstring(L, 2, &length);
  NSData *data = [NSData dataWithBytes:bytes ?: "" length:length];
  NSString *path = [NSTemporaryDirectory()
      stringByAppendingPathComponent:name.lastPathComponent];
  [data writeToFile:path atomically:YES];
  dispatch_async(dispatch_get_main_queue(), ^{
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[ [NSURL fileURLWithPath:path] ]
        applicationActivities:nil];
    [CDModTopViewController() presentViewController:share animated:YES
                                      completion:nil];
  });
  (void)ctx;
  return 0;
}
static int CDLuaUIPickDate(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  int ref = CDRefFunction(L, 2);
  CDNoteUnsupported(ctx, @"ui.pick_date (returns today, partial)");
  CDCallRef(ctx, ref, @[ @(NSDate.date.timeIntervalSince1970 * 1000) ]);
  return 0;
}
static int CDLuaUIWebAuth(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"ui.web_auth (ASWebAuthenticationSession)");
  NSString *url = CDLuaString(L, 1);
  if (url)
    [UIApplication.sharedApplication
        openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
  return 0;
}
static int CDLuaUIProfileTab(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"ui.profile_tab (partial)");
  return 0;
}
static int CDLuaUIPictureInPicture(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"ui.picture_in_picture (partial)");
  return 0;
}
static int CDLuaUIPrivacyScreen(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"ui.privacy_screen (partial)");
  return 0;
}
static int CDLuaUIScreen(lua_State *L) {
  CDPushValue(L, @{@"width" : @(UIScreen.mainScreen.bounds.size.width),
                   @"height" : @(UIScreen.mainScreen.bounds.size.height)});
  return 1;
}
static int CDLuaUIDecorate(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"ui.decorate (partial)");
  return 0;
}
static int CDLuaUIStyleText(lua_State *L) {
  // Returns the text unchanged; Cordz cannot restyle Phoenix text runs.
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"ui.style_text (partial)");
  lua_pushvalue(L, 1);
  return 1;
}
static int CDLuaUIRelabel(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"ui.relabel (partial)");
  return 0;
}
static int CDLuaUITooltip(lua_State *L) {
  CDShowToast(CDLuaString(L, 1) ?: @"");
  return 0;
}
static int CDLuaUIOpenChannel(lua_State *L) {
  CDOpenChannel(CDLuaString(L, 2) ?: CDLuaString(L, 1));
  return 0;
}
static int CDLuaUIPaste(lua_State *L) {
  CDComposerInsertText(UIPasteboard.generalPasteboard.string ?: @"");
  return 0;
}
static int CDLuaUIComposer(lua_State *L) {
  CDPushValue(L, @{@"text" : CDComposerText(),
                   @"channel_id" : CDCacheCurrentChannelID()
                       ?: [NSNull null]});
  return 1;
}

// ---------------------------------------------------- events/gateway/net

static int CDLuaEventsOn(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *event = CDLuaString(L, 1) ?: @"";
  int ref = CDRefFunction(L, 2);
  if (ref == LUA_NOREF) return 0;
  if (!ctx.eventTokens) ctx.eventTokens = [NSMutableArray array];
  [ctx.eventTokens addObject:event];
  CDAddEventListener(event, ^(NSDictionary *payload) {
    CDCallRef(ctx, ref, @[ payload ?: @{} ]);
  }, ctx.plugin.pluginID);
  lua_pushinteger(L, (lua_Integer)ctx.eventTokens.count);
  return 1;
}
static int CDLuaEventsOff(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  // Cordz listeners are owner-scoped; off() removes this plugin's set.
  CDRemoveEventListeners(ctx.plugin.pluginID);
  [ctx.eventTokens removeAllObjects];
  return 0;
}
static int CDLuaEventsGateway(lua_State *L) {
  // events.gateway(fn) shorthand for Gateway events.
  lua_pushstring(L, "Gateway");
  lua_insert(L, 1);
  return CDLuaEventsOn(L);
}
static int CDLuaEventsTap(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"events.tap (partial)");
  return 0;
}
static int CDLuaGatewayDispatch(lua_State *L) {
  NSString *type = CDLuaString(L, 1) ?: @"";
  NSDictionary *data = CDLuaTable(L, 2);
  CDDispatchLocalEvent(type, data);
  return 0;
}
static int CDLuaGatewaySend(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *payload = CDLuaTable(L, 1);
  BOOL sent = CDGatewaySendPayload(payload);
  if (!sent)
    CDNoteUnsupported(ctx, @"gateway.send (no captured socket yet)");
  lua_pushboolean(L, sent);
  return 1;
}
static int CDLuaGatewayResendPresence(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"gateway.resend_presence (partial)");
  return 0;
}
static int CDLuaNetRequest(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  int ref = CDRefFunction(L, 2);
  NSString *url = spec[@"url"] ?: @"";
  NSString *host = [NSURL URLWithString:url].host ?: @"";
  if (ctx.plugin.networkHosts.count && !CDHostAllowed(ctx, host)) {
    CDNoteUnsupported(ctx, [@"net.request host not declared: "
                               stringByAppendingString:host]);
    CDCallRef(ctx, ref, @[ @{@"ok" : @NO, @"status" : @0,
                             @"error" : @"host not declared in manifest"} ]);
    return 0;
  }
  NSString *body = nil;
  if ([spec[@"body"] isKindOfClass:NSString.class]) body = spec[@"body"];
  else if (spec[@"body"]) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:spec[@"body"]
                                                   options:0 error:nil];
    if (data)
      body = [[NSString alloc] initWithData:data
                                   encoding:NSUTF8StringEncoding];
  }
  CDNetRequest(spec[@"method"] ?: @"GET", url, spec[@"headers"], body,
      ^(NSString *text, NSInteger status, id json, NSString *error) {
    CDCallRef(ctx, ref, @[ @{
      @"ok" : @(error == nil && status < 400), @"status" : @(status),
      @"body" : text ?: @"", @"json" : json ?: [NSNull null],
      @"error" : error ?: [NSNull null]
    } ]);
  });
  return 0;
}
static int CDLuaNetIntercept(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"net.intercept (request rewriting, partial)");
  return 0;
}
static int CDLuaNetRelease(lua_State *L) { return 0; }
static int CDLuaNetRespond(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"net.respond (partial)");
  return 0;
}

// ------------------------------------------------- messages/commands/etc

static int CDLuaMessagesHook(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  if (lua_type(L, 1) != LUA_TTABLE) return 0;
  lua_getfield(L, 1, "receive");
  int receiveRef = CDRefFunction(L, -1);
  lua_pop(L, 1);
  lua_getfield(L, 1, "send");
  int sendRef = CDRefFunction(L, -1);
  lua_pop(L, 1);
  NSString *(^sendHook)(NSString *, NSString *) = nil;
  if (sendRef != LUA_NOREF)
    sendHook = ^NSString *(NSString *content, NSString *channelID) {
        if (!ctx.state || ctx.stopped) return nil;
        lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, sendRef);
        CDPushValue(ctx.state, @{@"content" : content ?: @"",
                                 @"channel_id" : channelID ?: [NSNull null]});
        CDPushValue(ctx.state, @{@"channel_id" : channelID ?: [NSNull null]});
        if (lua_pcall(ctx.state, 2, 1, 0) != LUA_OK) {
          lua_pop(ctx.state, 1);
          return nil;
        }
        id result = CDReadValue(ctx.state, -1);
        lua_pop(ctx.state, 1);
        if ([result isKindOfClass:NSString.class]) return result;
        if ([result isKindOfClass:NSDictionary.class])
          return result[@"content"];
        return nil;
      };
  void (^receiveHook)(NSDictionary *, NSString *) = nil;
  if (receiveRef != LUA_NOREF)
    receiveHook = ^(NSDictionary *message, NSString *channelID) {
        if (!ctx.state || ctx.stopped) return;
        lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, receiveRef);
        CDPushValue(ctx.state, message ?: @{});
        CDPushValue(ctx.state, @{@"channel_id" : channelID ?: [NSNull null],
                                 @"history" : @NO});
        if (lua_pcall(ctx.state, 2, 0, 0) != LUA_OK)
          lua_pop(ctx.state, 1);
      };
  CDAddMessageHook(ctx.plugin.pluginID, sendHook, receiveHook);
  return 0;
}
static int CDLuaMessagesTransform(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  int ref = CDRefFunction(L, 1);
  if (ref == LUA_NOREF) return 0;
  CDAddMessageHook(ctx.plugin.pluginID,
      ^NSString *(NSString *content, NSString *channelID) {
    if (!ctx.state || ctx.stopped) return nil;
    lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, ref);
    CDPushValue(ctx.state, content ?: @"");
    if (lua_pcall(ctx.state, 1, 1, 0) != LUA_OK) {
      lua_pop(ctx.state, 1);
      return nil;
    }
    NSString *result = CDLuaString(ctx.state, -1);
    lua_pop(ctx.state, 1);
    return result.length ? result : nil;
  }, nil);
  return 0;
}
static int CDLuaMessagesLayer(lua_State *L) {
  // layer(fn(message)->changed) + :redraw() — Cordz re-runs scans; the
  // callback itself cannot restyle Phoenix bubbles, so this is partial.
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"messages.layer (bubble restyle, partial)");
  lua_newtable(L);
  lua_pushcfunction(L, [](lua_State *inner) -> int {
    CDModsApply();
    return 0;
  });
  lua_setfield(L, -2, "redraw");
  return 1;
}
static int CDLuaMessagesSendLocal(lua_State *L) {
  NSDictionary *spec = CDLuaTable(L, 1);
  CDShowToast(spec[@"content"] ?: @"");
  return 0;
}
static int CDLuaMessagesPreview(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"messages.preview (partial)");
  return 0;
}
static int CDLuaMessagesGetText(lua_State *L) {
  lua_pushstring(L, [CDComposerText() UTF8String]);
  return 1;
}
static int CDLuaMessagesSetText(lua_State *L) {
  CDComposerSetText(CDLuaString(L, 1) ?: @"");
  return 0;
}
static int CDLuaCommandsRegister(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSDictionary *spec = CDLuaTable(L, 1);
  int ref = LUA_NOREF;
  if (lua_type(L, 1) == LUA_TTABLE) {
    lua_getfield(L, 1, "execute");
    ref = CDRefFunction(L, -1);
    lua_pop(L, 1);
  }
  NSString *name = spec[@"name"];
  if (!name.length || ref == LUA_NOREF) return 0;
  if (!ctx.commandNames) ctx.commandNames = [NSMutableArray array];
  [ctx.commandNames addObject:name];
  CDRegisterCommand(ctx.plugin.pluginID, name, spec[@"description"] ?: @"",
      ^(NSString *arguments) {
    if (!ctx.state || ctx.stopped) return;
    lua_rawgeti(ctx.state, LUA_REGISTRYINDEX, ref);
    CDPushValue(ctx.state, @{@"args" : arguments ?: @"",
                             @"arguments" : arguments ?: @""});
    if (lua_pcall(ctx.state, 1, 1, 0) != LUA_OK) {
      lua_pop(ctx.state, 1);
      return;
    }
    NSString *result = CDLuaString(ctx.state, -1);
    lua_pop(ctx.state, 1);
    if (result.length) CDComposerInsertText(result);
  });
  return 0;
}
static int CDLuaCommandsUnregister(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDUnregisterCommands(ctx.plugin.pluginID);
  [ctx.commandNames removeAllObjects];
  return 0;
}

// ------------------------------------------- files/secrets/db/media/misc

static NSString *CDPluginFilesDir(CDPluginContext *ctx) {
  NSString *dir = [[NSSearchPathForDirectoriesInDomains(
      NSDocumentDirectory, NSUserDomainMask, YES).firstObject
      stringByAppendingPathComponent:@"CordzPlugins"]
      stringByAppendingPathComponent:ctx.plugin.pluginID];
  [NSFileManager.defaultManager createDirectoryAtPath:dir
                          withIntermediateDirectories:YES
                                           attributes:nil error:nil];
  return dir;
}
static int CDLuaFilesList(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSArray *files = [NSFileManager.defaultManager
      contentsOfDirectoryAtPath:CDPluginFilesDir(ctx) error:nil] ?: @[];
  CDPushValue(L, files);
  return 1;
}
static int CDLuaFilesRead(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *name = (CDLuaString(L, 1) ?: @"").lastPathComponent;
  NSData *data = [NSData dataWithContentsOfFile:
      [CDPluginFilesDir(ctx) stringByAppendingPathComponent:name]];
  if (data) lua_pushlstring(L, (const char *)data.bytes, data.length);
  else lua_pushnil(L);
  return 1;
}
static int CDLuaFilesWrite(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *name = (CDLuaString(L, 1) ?: @"").lastPathComponent;
  size_t length = 0;
  const char *bytes = lua_tolstring(L, 2, &length);
  NSData *data = [NSData dataWithBytes:bytes ?: "" length:length];
  BOOL ok = [data writeToFile:
      [CDPluginFilesDir(ctx) stringByAppendingPathComponent:name]
                   atomically:YES];
  lua_pushboolean(L, ok);
  return 1;
}
static int CDLuaFilesRemove(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *name = (CDLuaString(L, 1) ?: @"").lastPathComponent;
  BOOL ok = [NSFileManager.defaultManager
      removeItemAtPath:[CDPluginFilesDir(ctx)
                           stringByAppendingPathComponent:name]
                 error:nil];
  lua_pushboolean(L, ok);
  return 1;
}
static int CDLuaFilesPick(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  int ref = CDRefFunction(L, 2);
  if (ref == LUA_NOREF) ref = CDRefFunction(L, 1);
  CDNoteUnsupported(ctx, @"files.pick (use AddAttachments picker, partial)");
  CDCallRef(ctx, ref, @[ [NSNull null], @"cancelled" ]);
  return 0;
}
static int CDLuaFilesRelease(lua_State *L) { return 0; }
static int CDLuaFilesReadUpload(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"files.read_upload (partial)");
  lua_pushnil(L);
  return 1;
}
static int CDLuaSecrets(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"get";
  NSString *key = CDLuaString(L, 1) ?: @"";
  NSString *account = [NSString stringWithFormat:@"%@.%@",
      ctx.plugin.pluginID, key];
  NSDictionary *query = @{
    (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword,
    (__bridge id)kSecAttrService : @"cordz.astral",
    (__bridge id)kSecAttrAccount : account,
  };
  if ([kind isEqualToString:@"get"]) {
    NSMutableDictionary *get = [query mutableCopy];
    get[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)get,
                                          &result);
    if (status == errSecSuccess && result) {
      NSData *data = (__bridge_transfer NSData *)result;
      lua_pushlstring(L, (const char *)data.bytes, data.length);
    } else lua_pushnil(L);
    return 1;
  }
  SecItemDelete((__bridge CFDictionaryRef)query);
  if ([kind isEqualToString:@"set"]) {
    size_t length = 0;
    const char *bytes = lua_tolstring(L, 2, &length);
    NSMutableDictionary *add = [query mutableCopy];
    add[(__bridge id)kSecValueData] =
        [NSData dataWithBytes:bytes ?: "" length:length];
    SecItemAdd((__bridge CFDictionaryRef)add, NULL);
  }
  return 0;
}
static int CDLuaDB(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"exec";
  NSString *sql = CDLuaString(L, 1) ?: @"";
  NSString *path = [CDPluginFilesDir(ctx)
      stringByAppendingPathComponent:@"plugin.db"];
  sqlite3 *db = NULL;
  if (sqlite3_open(path.UTF8String, &db) != SQLITE_OK) {
    if (db) sqlite3_close(db);
    lua_pushnil(L);
    return 1;
  }
  if ([kind isEqualToString:@"exec"]) {
    char *error = NULL;
    int rc = sqlite3_exec(db, sql.UTF8String, NULL, NULL, &error);
    if (error) sqlite3_free(error);
    sqlite3_close(db);
    lua_pushboolean(L, rc == SQLITE_OK);
    return 1;
  }
  sqlite3_stmt *stmt = NULL;
  NSMutableArray *rows = [NSMutableArray array];
  if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
    while (sqlite3_step(stmt) == SQLITE_ROW) {
      NSMutableDictionary *row = [NSMutableDictionary dictionary];
      for (int i = 0; i < sqlite3_column_count(stmt); i++) {
        const char *name = sqlite3_column_name(stmt, i);
        const unsigned char *text = sqlite3_column_text(stmt, i);
        row[name ? @(name) : [NSString stringWithFormat:@"%d", i]] =
            text ? @((const char *)text) : [NSNull null];
      }
      [rows addObject:row];
    }
  }
  if (stmt) sqlite3_finalize(stmt);
  sqlite3_close(db);
  CDPushValue(L, rows);
  return 1;
}
static int CDLuaMediaPicked(lua_State *L) {
  lua_pushnil(L);
  return 1;
}
static int CDLuaMediaOfferPick(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"media.offer_pick (partial)");
  lua_pushboolean(L, 0);
  return 1;
}
static int CDLuaMediaOnSave(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"media.on_save (partial)");
  return 0;
}
static int CDLuaMediaSetAudioRate(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"media.set_audio_rate (partial)");
  return 0;
}
static int CDLuaImageConvert(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *url = CDLuaString(L, 1) ?: @"";
  int ref = CDRefFunction(L, 2);
  CDNetRequest(@"GET", url, nil, nil,
      ^(NSString *text, NSInteger status, id json, NSString *error) {
    NSData *data = [text dataUsingEncoding:NSISOLatin1StringEncoding];
    UIImage *image = data ? [UIImage imageWithData:data] : nil;
    NSData *png = image ? UIImagePNGRepresentation(image) : nil;
    if (!png) {
      CDCallRef(ctx, ref, @[ [NSNull null] ]);
      return;
    }
    CDCallRef(ctx, ref, @[ @{
      @"data" : [[NSString alloc] initWithData:png
                                       encoding:NSISOLatin1StringEncoding]
          ?: @"",
      @"width" : @(image.size.width), @"height" : @(image.size.height)
    } ]);
  });
  return 0;
}
static int CDLuaImageMeasure(lua_State *L) {
  NSString *text = CDLuaString(L, 1) ?: @"";
  double size = lua_tonumber(L, 2) ?: 15;
  UIFont *font = [UIFont systemFontOfSize:size];
  CGSize measured = [text sizeWithAttributes:@{NSFontAttributeName : font}];
  CDPushValue(L, @{@"width" : @(measured.width),
                   @"height" : @(measured.height)});
  return 1;
}
static int CDLuaImageRender(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"image.render (partial)");
  lua_pushnil(L);
  return 1;
}
static int CDLuaAudioStream(lua_State *L) {
  NSString *url = CDLuaString(L, 1) ?: @"";
  NSURL *parsed = [NSURL URLWithString:url];
  if (!parsed) { lua_pushboolean(L, 0); return 1; }
  static AVPlayer *player;
  player = [AVPlayer playerWithURL:parsed];
  [player play];
  lua_pushboolean(L, 1);
  return 1;
}
static int CDLuaWebInject(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"web.inject (webview script injection)");
  return 0;
}
static int CDLuaBackground(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"";
  CDNoteUnsupported(ctx, [@"background." stringByAppendingString:kind]);
  lua_pushboolean(L, 0);
  return 1;
}
static int CDLuaCodeHighlight(lua_State *L) {
  lua_pushvalue(L, 1);
  return 1;
}
static int CDLuaProtobufSetBool(lua_State *L) {
  CDPluginContext *ctx = CDContext(L);
  CDNoteUnsupported(ctx, @"protobuf.set_bool_path (synced settings)");
  return 0;
}
static int CDLuaStorageAccount(lua_State *L) {
  // storage.account.get/set/remove — per-account namespaced storage.
  CDPluginContext *ctx = CDContext(L);
  NSString *kind = CDLuaString(L, lua_upvalueindex(1)) ?: @"get";
  NSString *key = CDLuaString(L, 1) ?: @"";
  NSString *storageKey = CDStorageKey(ctx,
      [@"account." stringByAppendingString:key]);
  if ([kind isEqualToString:@"get"]) {
    CDPushValue(L, [NSUserDefaults.standardUserDefaults
                       objectForKey:storageKey]);
    return 1;
  }
  if ([kind isEqualToString:@"set"]) {
    id value = CDReadValue(L, 2);
    if (value)
      [NSUserDefaults.standardUserDefaults setObject:value
                                              forKey:storageKey];
    return 0;
  }
  [NSUserDefaults.standardUserDefaults removeObjectForKey:storageKey];
  return 0;
}

static void CDSetFunc(lua_State *L, const char *name, lua_CFunction fn) {
  lua_pushcfunction(L, fn);
  lua_setfield(L, -2, name);
}

static void CDSetClosure(lua_State *L, const char *name, lua_CFunction fn,
                         NSString *upvalue) {
  lua_pushstring(L, [upvalue UTF8String]);
  lua_pushcclosure(L, fn, 1);
  lua_setfield(L, -2, name);
}
static void CDEnumTable(lua_State *L, const char *name,
                        NSArray<NSString *> *values) {
  lua_newtable(L);
  for (NSString *value in values) {
    lua_pushstring(L, [value UTF8String]);
    lua_setfield(L, -2, [value UTF8String]);
  }
  lua_setfield(L, -2, name);
}

static void CDInstallAstralTable(lua_State *L) {
  lua_newtable(L); // astral
  CDSetFunc(L, "log", CDLuaLog);
  CDSetFunc(L, "async", CDLuaAsync);
  CDSetFunc(L, "sleep", CDLuaSleep);
  CDSetClosure(L, "on_setting", CDLuaSettingsSet, @"");
  lua_pushcfunction(L, [](lua_State *inner) -> int {
    CDPluginContext *ctx = CDContext(inner);
    NSString *name = CDLuaString(inner, 1) ?: @"Plugin";
    lua_newtable(inner);
    lua_pushstring(inner, [name UTF8String]);
    lua_setfield(inner, -2, "__name");
    (void)ctx;
    return 1;
  });
  lua_setfield(L, -2, "class");

  lua_newtable(L); // ui
  CDSetFunc(L, "toast", CDLuaUIToast);
  CDSetFunc(L, "dialog", CDLuaUIAlert);
  CDSetFunc(L, "alert", CDLuaUIAlert);
  CDSetFunc(L, "confirm", CDLuaUIConfirm);
  CDSetFunc(L, "sheet", CDLuaUISheet);
  CDSetClosure(L, "sheet_update", CDLuaUINoopNote, @"ui.sheet_update");
  CDSetFunc(L, "insert", CDLuaUIInsert);
  CDSetFunc(L, "patch", CDLuaUIPatch);
  CDSetFunc(L, "node", CDLuaUINode);
  CDSetFunc(L, "refresh", CDLuaUIRefresh);
  CDSetFunc(L, "press", CDLuaUIPress);
  CDSetFunc(L, "open", CDLuaUIOpen);
  CDSetFunc(L, "open_channel", CDLuaUIOpenChannel);
  CDSetFunc(L, "copy", CDLuaUICopy);
  CDSetFunc(L, "paste", CDLuaUIPaste);
  CDSetFunc(L, "composer", CDLuaUIComposer);
  CDSetFunc(L, "composer_text", CDLuaUIComposerText);
  CDSetFunc(L, "composer_channel", CDLuaUIComposerChannel);
  CDSetFunc(L, "insert_text", CDLuaUIInsertText);
  CDSetFunc(L, "focus_composer", CDLuaUIFocusComposer);
  CDSetFunc(L, "composer_replying", CDLuaUIBoolFalse);
  CDSetFunc(L, "can_send_staged", CDLuaUIBoolFalse);
  CDSetFunc(L, "message_action", CDLuaUIMessageAction);
  CDSetFunc(L, "menu_action", CDLuaUIMenuAction);
  CDSetFunc(L, "composer_button", CDLuaUIComposerButton);
  CDSetFunc(L, "notify", CDLuaUINotify);
  CDSetFunc(L, "haptic", CDLuaUIHaptic);
  CDSetFunc(L, "dismiss", CDLuaUIDismiss);
  CDSetClosure(L, "dismiss_notifications", CDLuaUINoopNote,
               @"ui.dismiss_notifications");
  CDSetFunc(L, "theme", CDLuaUITheme);
  CDSetFunc(L, "screen", CDLuaUIScreen);
  CDSetFunc(L, "text_width", CDLuaUITextWidth);
  CDSetFunc(L, "last_message", CDLuaUILastMessage);
  CDSetFunc(L, "last_press", CDLuaUILastMessage);
  CDSetFunc(L, "share_file", CDLuaUIShareFile);
  CDSetFunc(L, "pick_date", CDLuaUIPickDate);
  CDSetFunc(L, "web_auth", CDLuaUIWebAuth);
  CDSetClosure(L, "cancel_web_auth", CDLuaUINoopNote, @"ui.cancel_web_auth");
  CDSetFunc(L, "profile_tab", CDLuaUIProfileTab);
  CDSetFunc(L, "picture_in_picture", CDLuaUIPictureInPicture);
  CDSetFunc(L, "privacy_screen", CDLuaUIPrivacyScreen);
  CDSetFunc(L, "decorate", CDLuaUIDecorate);
  CDSetFunc(L, "style_text", CDLuaUIStyleText);
  CDSetFunc(L, "relabel", CDLuaUIRelabel);
  CDSetFunc(L, "tooltip", CDLuaUITooltip);
  CDSetClosure(L, "mount", CDLuaUINoopNote, @"ui.mount");
  CDSetClosure(L, "message_background", CDLuaUINoopNote,
               @"ui.message_background");
  CDSetClosure(L, "media_under", CDLuaUINoopNote, @"ui.media_under");
  CDSetClosure(L, "image_rewrite", CDLuaUINoopNote, @"ui.image_rewrite");
  CDSetClosure(L, "text_transform", CDLuaUINoopNote, @"ui.text_transform");
  CDSetClosure(L, "style_sheets", CDLuaUINoopNote, @"ui.style_sheets");
  CDSetClosure(L, "app_background", CDLuaUINoopNote, @"ui.app_background");
  CDSetClosure(L, "composer_dock_size", CDLuaUINoopNote,
               @"ui.composer_dock_size");
  lua_newtable(L); // ui.build.*
  for (NSString *kind in @[ @"text", @"buttons", @"button", @"input",
                            @"row", @"column", @"image", @"icon",
                            @"divider", @"spacer", @"heading", @"code",
                            @"attachment", @"message", @"video" ])
    CDSetClosure(L, [kind UTF8String], CDLuaNodeConstructor, kind);
  lua_setfield(L, -2, "build");
  lua_setfield(L, -2, "ui");

  lua_newtable(L); // settings
  CDSetFunc(L, "get", CDLuaSettingsGet);
  CDSetFunc(L, "set", CDLuaSettingsSet);
  CDSetFunc(L, "register", CDLuaSettingsSet);
  CDSetFunc(L, "define", CDLuaSettingsSet);
  CDSetFunc(L, "option", CDLuaSettingsOption);
  CDSetFunc(L, "section", CDLuaSettingsSection);
  CDSetFunc(L, "on_change", CDLuaSettingsOnChange);
  for (NSString *kind in @[ @"switch", @"choice", @"number", @"text",
                            @"button", @"list", @"notice" ]) {
    lua_pushstring(L, [kind UTF8String]);
    lua_pushcclosure(L, CDLuaSettingsDefineGeneric, 1);
    lua_setfield(L, -2, [kind UTF8String]);
  }
  // settings.values live table
  lua_newtable(L);
  lua_pushvalue(L, -1);
  lua_setfield(L, LUA_REGISTRYINDEX, "cordz.values");
  lua_setfield(L, -2, "values");
  lua_setfield(L, -2, "settings");

  lua_newtable(L); // storage
  CDSetFunc(L, "get", CDLuaStorageGet);
  CDSetFunc(L, "set", CDLuaStorageSet);
  CDSetClosure(L, "remove", CDLuaStorageAccount, @"remove");
  lua_newtable(L);
  CDSetClosure(L, "get", CDLuaStorageAccount, @"get");
  CDSetClosure(L, "set", CDLuaStorageAccount, @"set");
  CDSetClosure(L, "remove", CDLuaStorageAccount, @"remove");
  lua_setfield(L, -2, "account");
  lua_setfield(L, -2, "storage");

  lua_newtable(L); // time
  lua_pushboolean(L, 0);
  lua_pushcclosure(L, CDLuaTimeAfter, 1);
  lua_setfield(L, -2, "after");
  lua_pushboolean(L, 1);
  lua_pushcclosure(L, CDLuaTimeAfter, 1);
  lua_setfield(L, -2, "every");
  CDSetFunc(L, "now_ms", CDLuaTimeNowMs);
  CDSetFunc(L, "iso", CDLuaTimeISO);
  CDSetFunc(L, "parse", CDLuaTimeParse);
  CDSetFunc(L, "cancel", CDLuaTimeCancel);
  lua_setfield(L, -2, "time");

  lua_newtable(L); // json
  CDSetFunc(L, "encode", CDLuaJSONEncode);
  CDSetFunc(L, "decode", CDLuaJSONDecode);
  CDSetFunc(L, "array", CDLuaJSONARRAY);
  lua_setfield(L, -2, "json");

  lua_newtable(L); // i18n
  CDSetFunc(L, "t", CDLuaI18nT);
  CDSetFunc(L, "locale", CDLuaI18nLocale);
  CDSetFunc(L, "fold", CDLuaI18nFold);
  CDSetFunc(L, "date", CDLuaI18nDate);
  CDSetFunc(L, "languages", CDLuaI18nLanguages);
  CDSetFunc(L, "compare", CDLuaI18nCompare);
  lua_setfield(L, -2, "i18n");

  lua_newtable(L); // discord
  CDSetFunc(L, "me", CDLuaDiscordMe);
  CDSetFunc(L, "fetch", CDLuaDiscordFetch);
  CDSetFunc(L, "request", CDLuaDiscordRequest);
  for (NSString *kind in @[ @"user", @"guild", @"guilds", @"channel",
                            @"channel_guild", @"member", @"message",
                            @"raw_message", @"relationship", @"muted",
                            @"ignored", @"nickname", @"readable", @"emoji",
                            @"emoji_named", @"sticker", @"permissions" ])
    CDSetClosure(L, [kind UTF8String], CDLuaDiscordLookup, kind);
  CDSetFunc(L, "avatar_url", CDLuaDiscordAvatarURL);
  CDSetFunc(L, "image_url", CDLuaDiscordImageURL);
  CDSetFunc(L, "stored", CDLuaDiscordStored);
  CDSetFunc(L, "stored_scan", CDLuaDiscordStoredScan);
  CDSetFunc(L, "synced_settings", CDLuaDiscordSyncedSettings);
  CDSetFunc(L, "change_synced_settings", CDLuaDiscordChangeSynced);
  CDSetFunc(L, "override_setting", CDLuaDiscordOverrideSetting);
  CDSetFunc(L, "clear_setting", CDLuaDiscordClearSetting);
  CDSetFunc(L, "mentions_me", CDLuaDiscordMentionsMe);
  CDSetFunc(L, "read_state", CDLuaDiscordReadState);
  lua_setfield(L, -2, "discord");

  lua_newtable(L); // events
  CDSetFunc(L, "on", CDLuaEventsOn);
  CDSetFunc(L, "subscribe", CDLuaEventsOn);
  CDSetFunc(L, "off", CDLuaEventsOff);
  CDSetFunc(L, "gateway", CDLuaEventsGateway);
  CDSetFunc(L, "tap", CDLuaEventsTap);
  lua_setfield(L, -2, "events");

  lua_newtable(L); // gateway
  CDSetFunc(L, "dispatch", CDLuaGatewayDispatch);
  CDSetFunc(L, "send", CDLuaGatewaySend);
  CDSetFunc(L, "resend_presence", CDLuaGatewayResendPresence);
  CDSetFunc(L, "on", CDLuaEventsGateway);
  lua_setfield(L, -2, "gateway");

  lua_newtable(L); // net
  CDSetFunc(L, "request", CDLuaNetRequest);
  CDSetFunc(L, "fetch", CDLuaNetFetch);
  CDSetFunc(L, "get", CDLuaNetFetch);
  CDSetFunc(L, "intercept", CDLuaNetIntercept);
  CDSetFunc(L, "release", CDLuaNetRelease);
  CDSetFunc(L, "respond", CDLuaNetRespond);
  lua_pushstring(L, "hold");
  lua_setfield(L, -2, "HOLD");
  lua_setfield(L, -2, "net");

  lua_newtable(L); // messages
  CDSetFunc(L, "hook", CDLuaMessagesHook);
  CDSetFunc(L, "transform", CDLuaMessagesTransform);
  CDSetFunc(L, "layer", CDLuaMessagesLayer);
  CDSetFunc(L, "send_local", CDLuaMessagesSendLocal);
  CDSetFunc(L, "preview", CDLuaMessagesPreview);
  CDSetFunc(L, "get_text", CDLuaMessagesGetText);
  CDSetFunc(L, "set_text", CDLuaMessagesSetText);
  lua_setfield(L, -2, "messages");

  lua_newtable(L); // commands
  CDSetFunc(L, "register", CDLuaCommandsRegister);
  CDSetFunc(L, "unregister", CDLuaCommandsUnregister);
  lua_setfield(L, -2, "commands");

  lua_newtable(L); // cache
  CDSetFunc(L, "lru", CDLuaCacheLRU);
  CDSetFunc(L, "lookup", CDLuaCacheLookup);
  lua_setfield(L, -2, "cache");

  lua_newtable(L); // files
  CDSetFunc(L, "list", CDLuaFilesList);
  CDSetFunc(L, "read", CDLuaFilesRead);
  CDSetFunc(L, "write", CDLuaFilesWrite);
  CDSetFunc(L, "remove", CDLuaFilesRemove);
  CDSetFunc(L, "pick", CDLuaFilesPick);
  CDSetFunc(L, "release", CDLuaFilesRelease);
  CDSetFunc(L, "read_upload", CDLuaFilesReadUpload);
  lua_setfield(L, -2, "files");

  lua_newtable(L); // secrets (Keychain)
  CDSetClosure(L, "get", CDLuaSecrets, @"get");
  CDSetClosure(L, "set", CDLuaSecrets, @"set");
  CDSetClosure(L, "delete", CDLuaSecrets, @"delete");
  lua_setfield(L, -2, "secrets");

  lua_newtable(L); // db (sqlite)
  CDSetClosure(L, "exec", CDLuaDB, @"exec");
  CDSetClosure(L, "query", CDLuaDB, @"query");
  lua_setfield(L, -2, "db");

  lua_newtable(L); // media
  CDSetFunc(L, "picked", CDLuaMediaPicked);
  CDSetFunc(L, "offer_pick", CDLuaMediaOfferPick);
  CDSetFunc(L, "on_save", CDLuaMediaOnSave);
  CDSetFunc(L, "set_audio_rate", CDLuaMediaSetAudioRate);
  lua_setfield(L, -2, "media");

  lua_newtable(L); // image
  CDSetFunc(L, "convert", CDLuaImageConvert);
  CDSetFunc(L, "measure", CDLuaImageMeasure);
  CDSetFunc(L, "render", CDLuaImageRender);
  lua_setfield(L, -2, "image");

  lua_newtable(L); // audio
  CDSetFunc(L, "stream", CDLuaAudioStream);
  lua_setfield(L, -2, "audio");

  lua_newtable(L); // web
  CDSetFunc(L, "inject", CDLuaWebInject);
  lua_setfield(L, -2, "web");

  lua_newtable(L); // background
  CDSetClosure(L, "keep_alive", CDLuaBackground, @"keep_alive");
  CDSetClosure(L, "push_registered", CDLuaBackground, @"push_registered");
  lua_setfield(L, -2, "background");

  lua_newtable(L); // toasts
  CDSetFunc(L, "show", CDLuaUIToast);
  CDSetFunc(L, "info", CDLuaUIToast);
  CDSetFunc(L, "success", CDLuaUIToast);
  CDSetFunc(L, "warning", CDLuaUIToast);
  CDSetFunc(L, "error", CDLuaUIToast);
  lua_setfield(L, -2, "toasts");

  lua_newtable(L); // text
  CDSetFunc(L, "truncate", CDLuaTextTruncate);
  CDSetFunc(L, "length", CDLuaTextLength);
  CDSetFunc(L, "graphemes", CDLuaTextGraphemes);
  lua_setfield(L, -2, "text");

  lua_newtable(L); // list
  CDSetFunc(L, "find", CDLuaListFind);
  CDSetFunc(L, "push_unique", CDLuaListPushUnique);
  lua_setfield(L, -2, "list");

  lua_newtable(L); // names
  CDSetFunc(L, "make", CDLuaNamesMake);
  CDSetFunc(L, "read", CDLuaNamesRead);
  lua_setfield(L, -2, "names");

  lua_newtable(L); // snowflake
  CDSetFunc(L, "timestamp", CDLuaSnowflakeTimestamp);
  CDSetFunc(L, "from_time", CDLuaSnowflakeFromTime);
  lua_setfield(L, -2, "snowflake");

  lua_newtable(L); // base64
  CDSetFunc(L, "encode", CDLuaBase64Encode);
  CDSetFunc(L, "decode", CDLuaBase64Decode);
  lua_setfield(L, -2, "base64");

  lua_newtable(L); // flags
  CDSetFunc(L, "any", CDLuaFlagsAny);
  CDSetFunc(L, "with", CDLuaFlagsWith);
  lua_setfield(L, -2, "flags");

  lua_newtable(L); // permissions
  CDSetFunc(L, "any", CDLuaPermissionsAny);
  lua_setfield(L, -2, "permissions");

  lua_newtable(L); // code
  CDSetFunc(L, "highlight", CDLuaCodeHighlight);
  lua_setfield(L, -2, "code");

  lua_newtable(L); // protobuf
  CDSetFunc(L, "set_bool_path", CDLuaProtobufSetBool);
  lua_setfield(L, -2, "protobuf");

  // Enums (string-valued; DispatchType maps to gateway event names).
  lua_newtable(L);
  for (NSString *value in @[
      @"ChannelCreate", @"ChannelDelete", @"ChannelRecipientAdd",
      @"ChannelRecipientRemove", @"ChannelUpdate", @"GuildCreate",
      @"GuildDelete", @"GuildMemberAdd", @"GuildMemberUpdate",
      @"GuildMembersChunk", @"MessageAck", @"MessageCreate",
      @"MessageDelete", @"MessageDeleteBulk", @"MessageReactionAdd",
      @"MessageReactionRemove", @"MessageUpdate", @"PresenceUpdate",
      @"Ready", @"ReadySupplemental", @"RelationshipAdd",
      @"RelationshipRemove", @"RelationshipUpdate", @"Resumed",
      @"SessionsReplace", @"ThreadCreate", @"ThreadDelete",
      @"ThreadListSync", @"ThreadMembersUpdate", @"ThreadUpdate",
      @"TypingStart", @"UserSettingsProtoUpdate", @"UserUpdate",
      @"VoiceStateUpdate"]) {
    // CamelCase -> SCREAMING_SNAKE gateway name.
    NSMutableString *snake = [NSMutableString string];
    for (NSUInteger i = 0; i < value.length; i++) {
      unichar c = [value characterAtIndex:i];
      if (c >= 'A' && c <= 'Z' && i > 0) [snake appendString:@"_"];
      [snake appendFormat:@"%c", (char)toupper(c)];
    }
    lua_pushstring(L, [snake UTF8String]);
    lua_setfield(L, -2, [value UTF8String]);
  }
  lua_setfield(L, -2, "DispatchType");
  CDEnumTable(L, "Event", @[ @"AppBackground", @"AppForeground",
      @"AudioPlayback", @"ComposerChange", @"Gateway", @"GatewaySend",
      @"GifPick", @"LinkOpen", @"MessageCreate", @"MessageFilter",
      @"MessagesAhead", @"NotificationReply", @"PictureInPictureStart",
      @"PictureInPictureStop", @"SheetChange", @"SoundPlay",
      @"StickerPick", @"VoiceGatewaySend" ]);
  CDEnumTable(L, "InsertNodeType",
              @[ @"Hscroll", @"Image", @"Input", @"Lottie", @"Native",
                 @"Player", @"Text", @"View" ]);
  CDEnumTable(L, "InsertPosition", @[ @"End", @"Start" ]);
  CDEnumTable(L, "SheetItemType",
              @[ @"Attachment", @"Buttons", @"Code", @"Column", @"Divider",
                 @"Heading", @"Icon", @"Image", @"Input", @"Message",
                 @"Row", @"Spacer", @"Text", @"Video" ]);
  CDEnumTable(L, "SheetColor", @[ @"Link", @"Muted", @"Primary" ]);
  CDEnumTable(L, "SheetAlign", @[ @"Center", @"Top" ]);
  CDEnumTable(L, "ButtonStyle", @[ @"Danger", @"Primary", @"Secondary" ]);
  CDEnumTable(L, "Align", @[ @"Center", @"Start" ]);
  CDEnumTable(L, "Justify", @[ @"Center", @"End" ]);
  CDEnumTable(L, "Direction", @[ @"Column", @"Row" ]);
  CDEnumTable(L, "FontWeight", @[ @"Bold", @"Regular", @"Semibold" ]);
  CDEnumTable(L, "TextAlign", @[ @"Center" ]);
  CDEnumTable(L, "TextKind",
              @[ @"Avatar", @"Header", @"Mention", @"Message", @"Typing",
                 @"Voter" ]);
  CDEnumTable(L, "TextStyle", @[ @"Bold", @"Italic", @"Underline" ]);
  CDEnumTable(L, "Target",
              @[ @"ChannelName", @"ComposerPlaceholder", @"MessageAuthor",
                 @"ProfileName" ]);
  CDEnumTable(L, "PatchNodeType", @[ @"Image", @"Stack", @"Text", @"View" ]);
  CDEnumTable(L, "ImageItemType", @[ @"Circle", @"Rect", @"Text" ]);
  CDEnumTable(L, "OptionType", @[ @"Boolean", @"String" ]);
  CDEnumTable(L, "MediaKind", @[ @"Image", @"Video" ]);
  CDEnumTable(L, "PickedMediaType", @[ @"Image", @"Video" ]);
  CDEnumTable(L, "BubbleGrouping", @[ @"Grouped", @"Joined", @"Separate" ]);
  CDEnumTable(L, "NamePlacement", @[ @"Above", @"Inside" ]);
  CDEnumTable(L, "ReplyPlacement", @[ @"Above", @"Bubble", @"Inside" ]);
  CDEnumTable(L, "TimePlacement", @[ @"Header", @"Hidden", @"Inline" ]);
  CDEnumTable(L, "Fact", @[ @"Key", @"ReplyToMe" ]);
  CDEnumTable(L, "NodeKind", @[ @"Channel" ]);
  lua_newtable(L); // MessageFlag numeric
  lua_pushinteger(L, 8192);
  lua_setfield(L, -2, "IsVoiceMessage");
  lua_pushinteger(L, 4096);
  lua_setfield(L, -2, "SuppressNotifications");
  lua_setfield(L, -2, "MessageFlag");
  lua_newtable(L); // Permission numeric bits
  NSDictionary *permissionBits = @{
    @"CREATE_INSTANT_INVITE" : @1, @"KICK_MEMBERS" : @2,
    @"BAN_MEMBERS" : @4, @"ADMINISTRATOR" : @8,
    @"MANAGE_CHANNELS" : @16, @"MANAGE_GUILD" : @32,
    @"ADD_REACTIONS" : @64, @"VIEW_AUDIT_LOG" : @128,
    @"PRIORITY_SPEAKER" : @256, @"STREAM" : @512,
    @"VIEW_CHANNEL" : @1024, @"SEND_MESSAGES" : @2048,
    @"SEND_TTS_MESSAGES" : @4096, @"MANAGE_MESSAGES" : @8192,
    @"EMBED_LINKS" : @16384, @"ATTACH_FILES" : @32768,
    @"READ_MESSAGE_HISTORY" : @65536, @"MENTION_EVERYONE" : @131072,
    @"USE_EXTERNAL_EMOJIS" : @262144, @"CONNECT" : @1048576,
    @"SPEAK" : @2097152, @"MUTE_MEMBERS" : @4194304,
    @"DEAFEN_MEMBERS" : @8388608, @"MOVE_MEMBERS" : @16777216,
    @"CHANGE_NICKNAME" : @67108864, @"MANAGE_NICKNAMES" : @134217728,
    @"MANAGE_ROLES" : @268435456, @"MANAGE_WEBHOOKS" : @536870912,
    @"MANAGE_EXPRESSIONS" : @1073741824, @"MANAGE_EMOJIS" : @1073741824,
    @"SEND" : @2048, @"EMBED" : @16384, @"MANAGE" : @8192,
  };
  for (NSString *name in permissionBits) {
    lua_pushnumber(L, [permissionBits[name] doubleValue]);
    lua_setfield(L, -2, [name UTF8String]);
  }
  lua_setfield(L, -2, "Permission");
  lua_newtable(L); // Color
  CDSetClosure(L, "from", CDLuaColorFrom, @"from");
  CDSetClosure(L, "rgb", CDLuaColorFrom, @"rgb");
  CDSetClosure(L, "argb", CDLuaColorFrom, @"argb");
  lua_pushinteger(L, 0x5865f2);
  lua_setfield(L, -2, "Blurple");
  lua_setfield(L, -2, "Color");
  for (NSString *kind in @[ @"Pill", @"Shape", @"CodeBlock" ])
    CDSetClosure(L, [kind UTF8String], CDLuaNodeConstructor, kind);

  // Unsupported astral.* access is recorded, never silent.
  lua_newtable(L);
  lua_pushstring(L, "");
  lua_setfield(L, -2, "__cordz_path");
  lua_pushcfunction(L, CDLuaUnsupportedIndex);
  lua_setfield(L, -2, "__index");
  lua_setmetatable(L, -2);

  lua_setglobal(L, "astral");
}

extern "C" BOOL CDRuntimeStartPlugin(CDAstralPlugin *plugin, NSString **errorMessage) {
  if (!CDRunning) CDRunning = [NSMutableDictionary dictionary];
  CDRuntimeStopPlugin(plugin.pluginID);
  NSString *mainPath = [plugin.directory
      stringByAppendingPathComponent:@"main.lua"];
  NSString *source = [NSString stringWithContentsOfFile:mainPath
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
  if (!source) {
    if (errorMessage)
      *errorMessage = @"Plugin has no readable main.lua.";
    return NO;
  }
  lua_State *L = luaL_newstate();
  if (!L) {
    if (errorMessage) *errorMessage = @"Could not start the Pluto runtime.";
    return NO;
  }
  // Selected safe libraries only: no package/io/os/http/socket/ffi/wasm.
  uint64_t libs = (1ULL << 0)   // base
                | (1ULL << 2)   // coroutine
                | (1ULL << 5)   // math
                | (1ULL << 7)   // string
                | (1ULL << 8)   // table
                | (1ULL << 9)   // utf8
                | (1ULL << 10)  // crypto
                | (1ULL << 11)  // json
                | (1ULL << 13)  // base64
                | (1ULL << 21)  // bigint
                | (1ULL << 22)  // xml
                | (1ULL << 23)  // regex
                | (1ULL << 25)  // canvas
                | (1ULL << 26)  // buffer
                | (1ULL << 28); // base58
  luaL_openselectedlibs(L, libs, 0);
  for (const char *global : {"io", "os", "http", "socket", "ffi", "wasm",
                             "package", "dofile", "loadfile", "debug"}) {
    lua_pushnil(L);
    lua_setglobal(L, global);
  }
  CDPluginContext *ctx = [CDPluginContext new];
  ctx.plugin = plugin;
  ctx.state = L;
  ctx.timers = [NSMutableArray array];
  ctx.settingsDefs = [NSMutableDictionary dictionary];
  ctx.onChange = [NSMutableDictionary dictionary];
  ctx.i18n = CDLoadI18n(plugin);
  lua_pushlightuserdata(L, (__bridge void *)ctx);
  lua_setfield(L, LUA_REGISTRYINDEX, "cordz.context");
  CDInstallAstralTable(L);
  lua_pushcfunction(L, CDLuaRequire);
  lua_setglobal(L, "require");

  NSString *chunkName = [@"@" stringByAppendingString:mainPath];
  if (luaL_loadbuffer(L, [source UTF8String], source.length,
                      [chunkName UTF8String]) != LUA_OK ||
      lua_pcall(L, 0, 0, 0) != LUA_OK) {
    const char *message = lua_tostring(L, -1);
    if (errorMessage)
      *errorMessage = [NSString stringWithFormat:@"Plugin error: %s",
                         message ?: "unknown"];
    CDNoteUnsupported([NSString stringWithFormat:@"load: %s",
                       message ?: "unknown"], plugin.pluginID);
    lua_close(L);
    return NO;
  }
  CDRunning[plugin.pluginID] = ctx;
  __weak CDPluginContext *weakCtx = ctx;
  NSTimer *refresh = [NSTimer scheduledTimerWithTimeInterval:3.0
      repeats:YES block:^(__unused NSTimer *timer) {
    CDPluginContext *strong = weakCtx;
    if (strong && !strong.stopped) CDRefreshInserts(strong);
  }];
  [ctx.timers addObject:refresh];
  [CDSettings.shared bumpCounter:@"astral.running"];
  return YES;
}

extern "C" void CDRuntimeStopPlugin(NSString *pluginID) {
  CDPluginContext *ctx = CDRunning[pluginID];
  if (!ctx) return;
  ctx.stopped = YES;
  if (ctx.state) {
    lua_getglobal(ctx.state, "astral");
    if (lua_istable(ctx.state, -1)) {
      lua_getfield(ctx.state, -1, "on_stop");
      if (lua_isfunction(ctx.state, -1))
        lua_pcall(ctx.state, 0, 0, 0);
      else
        lua_pop(ctx.state, 1);
    }
    lua_pop(ctx.state, 1);
  }
  CDRemoveEventListeners(pluginID);
  CDRemoveMessageHooks(pluginID);
  CDUnregisterCommands(pluginID);
  for (NSDictionary *insert in ctx.inserts ?: @[])
    CDRemoveOverlays([NSString stringWithFormat:@"astral.%@.%@",
        pluginID, insert[@"id"] ?: @""]);
  for (NSTimer *timer in ctx.timers) [timer invalidate];
  if (ctx.state) {
    lua_close(ctx.state);
    ctx.state = NULL;
  }
  [CDRunning removeObjectForKey:pluginID];
}

#else // no Pluto

extern "C" BOOL CDRuntimeStartPlugin(CDAstralPlugin *plugin, NSString **errorMessage) {
  CDNoteUnsupported(@"runtime (built without Pluto)", plugin.pluginID);
  if (errorMessage)
    *errorMessage = @"This Cordz build has no Pluto runtime "
                    @"(CORDZ_NO_PLUTO=1), so astral plugins cannot run yet.";
  return NO;
}

extern "C" void CDRuntimeStopPlugin(NSString *pluginID) {
  [CDRunning removeObjectForKey:pluginID];
}

#endif
