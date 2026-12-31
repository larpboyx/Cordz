#import "CDAstral.h"
#import "CDSettings.h"
#if CORDZ_HAS_RUST
#import "CDCore.h"
#endif
#import <zlib.h>

// Runtime bridge, implemented in CDAstralRuntime.mm (Pluto) or stubbed there
// when built with CORDZ_NO_PLUTO=1.
extern BOOL CDRuntimeStartPlugin(CDAstralPlugin *plugin, NSString **errorMessage);
extern void CDRuntimeStopPlugin(NSString *pluginID);
extern NSString *CDRuntimeDiagnostics(void);
extern NSString *CDRuntimeDescription(void);

@implementation CDAstralPlugin
- (NSDictionary *)dictionaryRepresentation {
  return @{
    @"id" : self.pluginID ?: @"",
    @"name" : self.name ?: @"",
    @"description" : self.pluginDescription ?: @"",
    @"version" : self.version ?: @"",
    @"minAPIVersion" : self.minAPIVersion ?: @"",
    @"permissions" : self.permissions ?: @[],
    @"networkHosts" : self.networkHosts ?: @[],
    @"authors" : self.authors ?: @[],
    @"directory" : self.directory ?: @"",
    @"enabled" : @(self.enabled),
    @"lastError" : self.lastError ?: @"",
  };
}
+ (instancetype)pluginFromDictionary:(NSDictionary *)dict {
  CDAstralPlugin *plugin = [CDAstralPlugin new];
  plugin.pluginID = dict[@"id"];
  plugin.name = dict[@"name"];
  plugin.pluginDescription = dict[@"description"];
  plugin.version = dict[@"version"];
  plugin.minAPIVersion = dict[@"minAPIVersion"];
  plugin.permissions = dict[@"permissions"];
  plugin.networkHosts = dict[@"networkHosts"];
  plugin.authors = dict[@"authors"];
  plugin.directory = dict[@"directory"];
  plugin.enabled = [dict[@"enabled"] boolValue];
  plugin.lastError = [dict[@"lastError"] length] ? dict[@"lastError"] : nil;
  return plugin.pluginID.length ? plugin : nil;
}
@end

// ------------------------------------------------------------- manifest.toml
// Small TOML subset parser for astral manifests: string keys, string arrays,
// and [[authors]] tables with name/id. Unknown keys are ignored, not fatal.

static NSString *CDTomlString(NSString *line) {
  NSRange first = [line rangeOfString:@"\""];
  NSRange last = [line rangeOfString:@"\"" options:NSBackwardsSearch];
  if (first.location == NSNotFound || last.location <= first.location)
    return nil;
  return [line substringWithRange:
      NSMakeRange(first.location + 1, last.location - first.location - 1)];
}

static NSArray<NSString *> *CDTomlStringArray(NSString *line) {
  NSMutableArray *result = [NSMutableArray array];
  NSRegularExpression *regex = [NSRegularExpression
      regularExpressionWithPattern:@"\"([^\"]*)\"" options:0 error:nil];
  for (NSTextCheckingResult *match in
       [regex matchesInString:line options:0
                        range:NSMakeRange(0, line.length)])
    [result addObject:[line substringWithRange:[match rangeAtIndex:1]]];
  return result;
}

static CDAstralPlugin *CDParseManifest(NSString *text, NSString **errorMessage) {
  CDAstralPlugin *plugin = [CDAstralPlugin new];
  NSMutableArray<NSString *> *authors = [NSMutableArray array];
  BOOL inAuthors = NO;
  for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
    NSString *line = [raw stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    if (!line.length || [line hasPrefix:@"#"]) continue;
    if ([line hasPrefix:@"[["]) {
      inAuthors = [line containsString:@"authors"];
      continue;
    }
    if ([line hasPrefix:@"["]) { inAuthors = NO; continue; }
    NSRange eq = [line rangeOfString:@"="];
    if (eq.location == NSNotFound) continue;
    NSString *key = [[line substringToIndex:eq.location]
        stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet];
    NSString *value = [line substringFromIndex:eq.location + 1];
    if (inAuthors) {
      if ([key isEqualToString:@"name"]) {
        NSString *name = CDTomlString(value);
        if (name) [authors addObject:name];
      }
      continue;
    }
    if ([key isEqualToString:@"id"]) plugin.pluginID = CDTomlString(value);
    else if ([key isEqualToString:@"name"]) plugin.name = CDTomlString(value);
    else if ([key isEqualToString:@"description"])
      plugin.pluginDescription = CDTomlString(value);
    else if ([key isEqualToString:@"version"])
      plugin.version = CDTomlString(value);
    else if ([key isEqualToString:@"min_api_version"])
      plugin.minAPIVersion = CDTomlString(value);
    else if ([key isEqualToString:@"permissions"])
      plugin.permissions = CDTomlStringArray(value);
    else if ([key isEqualToString:@"network_hosts"])
      plugin.networkHosts = CDTomlStringArray(value);
  }
  plugin.authors = authors;
  if (!plugin.pluginID.length || !plugin.name.length) {
    if (errorMessage)
      *errorMessage = @"manifest.toml is missing its id or name, so Cordz "
                      @"cannot tell what this plugin is.";
    return nil;
  }
  plugin.version = plugin.version ?: @"0.0.0";
  plugin.permissions = plugin.permissions ?: @[];
  plugin.networkHosts = plugin.networkHosts ?: @[];
  return plugin;
}

// ----------------------------------------------------------------- zip reader
// Minimal zip extractor (stored + deflate via zlib) so plugin .zip imports
// need no third-party code. Paths are sanitised against traversal.

static uint16_t CDRead16(const uint8_t *p) { return p[0] | (p[1] << 8); }
static uint32_t CDRead32(const uint8_t *p) {
  return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24);
}

static BOOL CDExtractZip(NSData *data, NSString *destDir,
                         NSString **errorMessage) {
  const uint8_t *bytes = data.bytes;
  NSUInteger length = data.length;
  if (length < 22) {
    if (errorMessage) *errorMessage = @"That zip is too small to be a plugin.";
    return NO;
  }
  // Find the End Of Central Directory record.
  NSInteger eocd = -1;
  for (NSInteger i = (NSInteger)length - 22;
       i >= 0 && i > (NSInteger)length - 66000; i--) {
    if (CDRead32(bytes + i) == 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) {
    if (errorMessage)
      *errorMessage = @"That file is not a readable zip archive.";
    return NO;
  }
  uint16_t entries = CDRead16(bytes + eocd + 10);
  uint32_t cdOffset = CDRead32(bytes + eocd + 16);
  NSFileManager *fm = NSFileManager.defaultManager;
  NSUInteger pos = cdOffset;
  NSUInteger extracted = 0;
  for (uint16_t i = 0; i < entries && pos + 46 <= length; i++) {
    if (CDRead32(bytes + pos) != 0x02014b50) break;
    uint16_t method = CDRead16(bytes + pos + 10);
    uint32_t compSize = CDRead32(bytes + pos + 20);
    uint32_t rawSize = CDRead32(bytes + pos + 24);
    uint16_t nameLen = CDRead16(bytes + pos + 28);
    uint16_t extraLen = CDRead16(bytes + pos + 30);
    uint16_t commentLen = CDRead16(bytes + pos + 32);
    uint32_t localOffset = CDRead32(bytes + pos + 42);
    if (pos + 46 + nameLen > length) break;
    NSString *name = [[NSString alloc]
        initWithBytes:bytes + pos + 46 length:nameLen
             encoding:NSUTF8StringEncoding];
    pos += 46 + nameLen + extraLen + commentLen;
    if (!name.length || [name hasSuffix:@"/"]) continue;
    if ([name containsString:@".."] || [name hasPrefix:@"/"]) continue;
    if (rawSize > 20 * 1024 * 1024) continue;
    if (localOffset + 30 > length ||
        CDRead32(bytes + localOffset) != 0x04034b50)
      continue;
    uint16_t localNameLen = CDRead16(bytes + localOffset + 26);
    uint16_t localExtraLen = CDRead16(bytes + localOffset + 28);
    NSUInteger dataStart = localOffset + 30 + localNameLen + localExtraLen;
    if (dataStart + compSize > length) continue;
    NSData *fileData = nil;
    if (method == 0) {
      fileData = [NSData dataWithBytes:bytes + dataStart length:compSize];
    } else if (method == 8) {
      NSMutableData *out = [NSMutableData dataWithLength:rawSize];
      z_stream stream = {0};
      stream.next_in = (Bytef *)(bytes + dataStart);
      stream.avail_in = compSize;
      stream.next_out = out.mutableBytes;
      stream.avail_out = rawSize;
      if (inflateInit2(&stream, -15) == Z_OK) {
        if (inflate(&stream, Z_FINISH) == Z_STREAM_END)
          fileData = out;
        inflateEnd(&stream);
      }
    }
    if (!fileData) continue;
    NSString *dest = [destDir stringByAppendingPathComponent:name];
    [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:nil];
    if ([fileData writeToFile:dest atomically:YES]) extracted++;
  }
  if (!extracted) {
    if (errorMessage)
      *errorMessage = @"No files could be extracted from that zip. "
                      @"Import the plugin folder instead.";
    return NO;
  }
  return YES;
}

static NSString *CDFindManifest(NSString *dir) {
  NSFileManager *fm = NSFileManager.defaultManager;
  NSString *direct = [dir stringByAppendingPathComponent:@"manifest.toml"];
  if ([fm fileExistsAtPath:direct]) return direct;
  for (NSString *entry in [fm contentsOfDirectoryAtPath:dir error:nil]) {
    NSString *candidate = [[dir stringByAppendingPathComponent:entry]
        stringByAppendingPathComponent:@"manifest.toml"];
    if ([fm fileExistsAtPath:candidate]) return candidate;
  }
  return nil;
}

// -------------------------------------------------------------------- manager

@interface CDAstral ()
@property (nonatomic, strong) NSMutableArray<CDAstralPlugin *> *mutablePlugins;
@end

@implementation CDAstral

+ (instancetype)shared {
  static CDAstral *instance;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    instance = [CDAstral new];
    instance.mutablePlugins = [NSMutableArray array];
    NSArray *saved = [NSUserDefaults.standardUserDefaults
        arrayForKey:@"cordz.astral.plugins"];
    for (NSDictionary *dict in saved) {
      CDAstralPlugin *plugin = [CDAstralPlugin pluginFromDictionary:dict];
      if (plugin) [instance.mutablePlugins addObject:plugin];
    }
  });
  return instance;
}

- (NSArray<CDAstralPlugin *> *)plugins {
  return [self.mutablePlugins copy];
}

- (void)save {
  NSMutableArray *saved = [NSMutableArray array];
  for (CDAstralPlugin *plugin in self.mutablePlugins)
    [saved addObject:plugin.dictionaryRepresentation];
  [NSUserDefaults.standardUserDefaults setObject:saved
                                          forKey:@"cordz.astral.plugins"];
}

- (NSString *)pluginsRoot {
  NSString *docs = NSSearchPathForDirectoriesInDomains(
      NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  NSString *root = [docs stringByAppendingPathComponent:@"CordzPlugins"];
  [NSFileManager.defaultManager createDirectoryAtPath:root
      withIntermediateDirectories:YES attributes:nil error:nil];
  return root;
}

- (void)importFromURL:(NSURL *)url
           completion:(void (^)(CDAstralPlugin *, NSString *))completion {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSString *errorMessage = nil;
    CDAstralPlugin *plugin = nil;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    @try {
      NSString *staging = [[self pluginsRoot]
          stringByAppendingPathComponent:
              [@"staging-" stringByAppendingString:NSUUID.UUID.UUIDString]];
      [NSFileManager.defaultManager createDirectoryAtPath:staging
          withIntermediateDirectories:YES attributes:nil error:nil];
      BOOL isDirectory = NO;
      [NSFileManager.defaultManager fileExistsAtPath:url.path
                                         isDirectory:&isDirectory];
      if (isDirectory) {
        NSError *copyError = nil;
        for (NSString *entry in [NSFileManager.defaultManager
                 contentsOfDirectoryAtPath:url.path error:nil]) {
          [NSFileManager.defaultManager
              copyItemAtPath:[url.path stringByAppendingPathComponent:entry]
                      toPath:[staging stringByAppendingPathComponent:entry]
                       error:&copyError];
        }
        if (copyError)
          errorMessage = [NSString stringWithFormat:
              @"Could not copy that folder: %@", copyError.localizedDescription];
      } else if ([url.pathExtension.lowercaseString isEqualToString:@"zip"]) {
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (!data.length)
          errorMessage = @"That zip could not be read. If it is in iCloud, "
                         @"download it in Files first, then import again.";
        else
          CDExtractZip(data, staging, &errorMessage);
      } else {
        errorMessage = @"Pick an astral plugin .zip or its folder "
                       @"(the one containing manifest.toml).";
      }
      NSString *manifestPath = errorMessage ? nil : CDFindManifest(staging);
      if (!errorMessage && !manifestPath)
        errorMessage = @"No manifest.toml found, so this does not look like "
                       @"an astral plugin.";
      if (manifestPath) {
        NSString *text = [NSString stringWithContentsOfFile:manifestPath
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
        plugin = CDParseManifest(text ?: @"", &errorMessage);
      }
      if (plugin) {
        NSString *pluginDir = manifestPath.stringByDeletingLastPathComponent;
        NSString *safeID = [[plugin.pluginID
            componentsSeparatedByCharactersInSet:
                [NSCharacterSet characterSetWithCharactersInString:@"/\\:"]]
            componentsJoinedByString:@"-"];
        NSString *dest = [[self pluginsRoot]
            stringByAppendingPathComponent:safeID];
        [NSFileManager.defaultManager removeItemAtPath:dest error:nil];
        NSError *moveError = nil;
        [NSFileManager.defaultManager moveItemAtPath:pluginDir
                                              toPath:dest error:&moveError];
        if (moveError) {
          errorMessage = [NSString stringWithFormat:
              @"Could not store the plugin: %@", moveError.localizedDescription];
          plugin = nil;
        } else {
          plugin.directory = dest;
          plugin.enabled = NO; // permissions sheet first, always
        }
      }
      [NSFileManager.defaultManager removeItemAtPath:staging error:nil];
    } @catch (NSException *e) {
      errorMessage = [NSString stringWithFormat:@"Import failed: %@", e.reason];
      plugin = nil;
    }
    if (scoped) [url stopAccessingSecurityScopedResource];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (plugin) {
        [self.mutablePlugins
            removeObjectsAtIndexes:
                [self.mutablePlugins indexesOfObjectsPassingTest:
                    ^BOOL(CDAstralPlugin *existing, NSUInteger idx, BOOL *stop) {
                      return [existing.pluginID isEqualToString:plugin.pluginID];
                    }]];
        [self.mutablePlugins addObject:plugin];
        [self save];
        [CDSettings.shared bumpCounter:@"astral.imported"];
      }
      if (completion) completion(plugin, errorMessage);
    });
  });
}

// Plugins actually running in this process. Persisted `enabled` alone
// does not mean running (fresh launch), so lifecycle state derives
// from this set, not the saved flag.
static NSMutableSet<NSString *> *CDRunningPluginIDs(void) {
  static NSMutableSet<NSString *> *ids;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ ids = [NSMutableSet set]; });
  return ids;
}

- (void)setPlugin:(CDAstralPlugin *)plugin enabled:(BOOL)enabled {
#if CORDZ_HAS_RUST
  // Lifecycle transitions are decided by the Rust core state machine:
  // disabled/failed -> starting -> running/failed, never half-enabled.
  int state = [CDRunningPluginIDs() containsObject:plugin.pluginID]
                  ? 2
                  : (plugin.lastError.length ? 3 : 0);
  if (cordz_plugin_transition(state, enabled ? 0 : 3) < 0 && enabled) {
    // Already running: enabling again is a no-op, not a restart.
    return;
  }
#endif
  plugin.enabled = enabled;
  [self save];
  if (enabled) {
    NSString *errorMessage = nil;
    if (!CDRuntimeStartPlugin(plugin, &errorMessage)) {
#if CORDZ_HAS_RUST
      (void)cordz_plugin_transition(1, 2); // starting -> failed
#endif
      plugin.enabled = NO;
      [CDRunningPluginIDs() removeObject:plugin.pluginID];
      plugin.lastError = errorMessage ?: @"unknown runtime error";
      [self save];
      [CDSettings.shared bumpCounter:@"astral.startFailed"];
      NSLog(@"[Cordz] astral plugin %@ failed: %@", plugin.pluginID,
            errorMessage);
    } else {
#if CORDZ_HAS_RUST
      (void)cordz_plugin_transition(1, 1); // starting -> running
#endif
      plugin.lastError = nil;
      [CDRunningPluginIDs() addObject:plugin.pluginID];
      [self save];
      [CDSettings.shared bumpCounter:@"astral.started"];
    }
  } else {
    CDRuntimeStopPlugin(plugin.pluginID);
    [CDRunningPluginIDs() removeObject:plugin.pluginID];
  }
}

- (void)deletePlugin:(CDAstralPlugin *)plugin {
  CDRuntimeStopPlugin(plugin.pluginID);
  [CDRunningPluginIDs() removeObject:plugin.pluginID];
  [NSFileManager.defaultManager removeItemAtPath:plugin.directory error:nil];
  [self.mutablePlugins removeObject:plugin];
  [self save];
}

- (void)startEnabledPlugins {
  for (CDAstralPlugin *plugin in self.mutablePlugins)
    if (plugin.enabled) [self setPlugin:plugin enabled:YES];
}

- (NSString *)diagnostics {
  NSMutableString *out = [NSMutableString string];
  [out appendFormat:@"Astral plugins: %lu imported, runtime: %@\n",
       (unsigned long)self.mutablePlugins.count, CDRuntimeDescription()];
  for (CDAstralPlugin *plugin in self.mutablePlugins)
    [out appendFormat:@"  %@ %@ (%@) %@%@\n", plugin.name, plugin.version,
         plugin.pluginID, plugin.enabled ? @"enabled" : @"disabled",
         plugin.lastError.length
             ? [NSString stringWithFormat:@" FAILED: %@", plugin.lastError]
             : @""];
#if CORDZ_HAS_RUST
  [out appendFormat:@"Core: %s\n", cordz_core_version()];
#endif
  [out appendString:CDRuntimeDiagnostics()];
  return out;
}

+ (NSString *)runtimeDescription { return CDRuntimeDescription(); }

@end
