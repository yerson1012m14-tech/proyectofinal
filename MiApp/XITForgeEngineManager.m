#import "XITForgeEngineManager.h"
#import <dlfcn.h>

static NSString *XITTestOwnDirectory(NSString *label, NSSearchPathDirectory directory) {
    NSArray<NSString *> *paths =
        NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES);
    NSString *folder = paths.firstObject;
    if (!folder.length) {
        return [NSString stringWithFormat:@"%@: no se obtuvo ruta", label];
    }

    // Archivo nuevo y único: evita sobrescribir archivos de la aplicación.
    NSString *filename = [NSString stringWithFormat:@".xitforge-diagnostic-%@.tmp",
        [[NSUUID UUID] UUIDString]];
    NSString *file = [folder stringByAppendingPathComponent:filename];
    NSString *nonce = [[NSUUID UUID] UUIDString];
    NSData *expected = [nonce dataUsingEncoding:NSUTF8StringEncoding];

    NSError *writeError = nil;
    BOOL wrote = [expected writeToFile:file
                              options:NSDataWritingAtomic
                                error:&writeError];
    if (!wrote) {
        return [NSString stringWithFormat:@"%@: escritura FALLÓ (%@)",
            label, writeError.localizedDescription ?: @"error desconocido"];
    }

    NSError *readError = nil;
    NSData *observed = [NSData dataWithContentsOfFile:file
                                              options:0
                                                error:&readError];
    BOOL matches = observed && [observed isEqualToData:expected];

    NSError *deleteError = nil;
    BOOL removed = [[NSFileManager defaultManager] removeItemAtPath:file
                                                              error:&deleteError];

    if (!matches) {
        return [NSString stringWithFormat:@"%@: lectura FALLÓ (%@). Limpieza: %@",
            label,
            readError.localizedDescription ?: @"contenido distinto",
            removed ? @"OK" : @"falló"];
    }
    if (!removed) {
        return [NSString stringWithFormat:@"%@: lectura/escritura OK, borrado FALLÓ (%@)",
            label, deleteError.localizedDescription ?: @"error desconocido"];
    }
    return [NSString stringWithFormat:@"%@: lectura, escritura y borrado OK", label];
}

@implementation XITForgeEngineManager

+ (NSDictionary<NSString *, id> *)buildManifest {
    NSString *path = [[NSBundle mainBundle]
        pathForResource:@"XITForgeEngineManifest" ofType:@"json"];
    if (!path.length) return @{};

    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length) return @{};

    id manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![manifest isKindOfClass:[NSDictionary class]]) return @{};
    NSArray *components = manifest[@"components"];
    if (![components isKindOfClass:[NSArray class]]) return @{};
    for (id component in components) {
        if ([component isKindOfClass:[NSDictionary class]] &&
            [component[@"id"] isEqual:@"FilzaSlop"]) {
            NSMutableDictionary *filtered = [manifest mutableCopy];
            filtered[@"components"] = @[component];
            return filtered;
        }
    }
    return @{};
}

+ (BOOL)filzaSymbolsAvailable {
    // Solo comprueba símbolos; no invoca exploits ni cambia permisos.
    return dlsym(RTLD_DEFAULT, "MCMFilzaStart") != NULL &&
           dlsym(RTLD_DEFAULT, "MCMFilzaDataContainerPath") != NULL;
}

+ (NSString *)diagnosticReport {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"iOS: %@",
        [NSProcessInfo processInfo].operatingSystemVersionString]];

    BOOL filzaAPI = [self filzaSymbolsAvailable];
    [lines addObject:[NSString stringWithFormat:@"FilzaSlop: %@",
        filzaAPI ? @"API base detectada" : @"API base no detectada"]];

    // Mostrar la biblioteca que contiene el símbolo, si es posible.
    void *symbol = dlsym(RTLD_DEFAULT, "MCMFilzaStart");
    if (symbol) {
        Dl_info info = {0};
        if (dladdr(symbol, &info) != 0 && info.dli_fname) {
            NSString *library = [[NSString stringWithUTF8String:info.dli_fname]
                lastPathComponent];
            if (library.length) {
                [lines addObject:[NSString stringWithFormat:@"Biblioteca cargada: %@",
                    library]];
            }
        }
    }
    [lines addObject:@"Acceso de FilzaSlop a otras aplicaciones: NO probado."];

    if ([self buildManifest].count == 0) {
        [lines addObject:@"Manifiesto ausente o ilegible en la IPA."];
    }
    [lines addObject:@"Prueba local disponible: solo Documents/Caches de XITFORGE."];
    return [lines componentsJoinedByString:@"\n\n"];
}


+ (NSString *)localSandboxTestReport {
    // Nunca usa rutas de terceros, escalada de privilegios ni funciones
    // de FilzaSlop. Solo invocación explícita del usuario en Ajustes.
    NSString *documents = XITTestOwnDirectory(@"Documents", NSDocumentDirectory);
    NSString *caches = XITTestOwnDirectory(@"Caches", NSCachesDirectory);

    return [NSString stringWithFormat:
        @"Prueba del sandbox PROPIO de XITFORGE\n\n%@\n\n%@\n\n"
        @"Esta prueba solo usa las carpetas Documents y Caches de XITFORGE.",
        documents, caches];
}

@end
