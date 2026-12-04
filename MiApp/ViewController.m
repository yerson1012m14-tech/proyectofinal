#import "ViewController.h"
#import "worse_query.h"
#import "pathleak.h"
#include <sys/xattr.h>

// App Group que controlas (mismo que usa tu ContentView)
static NSString *const kAppGroup = @"group.cc.forcequit.worse-query";
static NSString *const kDataRoot = @"/private/var/mobile/Containers/Data/Application";

@protocol XFExploreApplicationInfo <NSObject>
- (NSString *)applicationIdentifier;
@end

@protocol XFExploreWorkspace <NSObject>
+ (instancetype)defaultWorkspace;
- (NSArray<id<XFExploreApplicationInfo>> *)allApplications;
@end

#pragma mark - Motor (helpers)

// Consume la sandbox extension con los flags correctos según iOS/ruta
static int64_t consumirExtension(NSString *target) {
    BOOL alt = NO;
    if ([target containsString:@"/var/mobile/Containers/Shared/AppGroup"] &&
        NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26) {
        alt = YES;
    }
    return worse_query(target, kAppGroup, alt, false);
}

// Lee el bundle ID real de un contenedor vía xattr (requiere handle consumido)
static NSString *bundleIDDeRuta(NSString *ruta) {
    char buf[512];
    ssize_t len = getxattr(ruta.fileSystemRepresentation,
                           "com.apple.containermanager.identifier",
                           buf, sizeof(buf) - 1, 0, 0);
    if (len <= 0) return nil;
    buf[len] = 0;
    return [NSString stringWithUTF8String:buf];
}

static NSString *fmtSize(unsigned long long b) {
    if (b < 1024) return [NSString stringWithFormat:@"%llu B", b];
    if (b < 1024 * 1024) return [NSString stringWithFormat:@"%.1f KB", b / 1024.0];
    if (b < 1024 * 1024 * 1024) return [NSString stringWithFormat:@"%.1f MB", b / (1024.0 * 1024.0)];
    return [NSString stringWithFormat:@"%.2f GB", b / (1024.0 * 1024.0 * 1024.0)];
}

static void ponerIcono(UITableViewCell *c, NSString *nombre, UIColor *tinte) {
    c.imageView.image = [[UIImage systemImageNamed:nombre] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    c.imageView.tintColor = tinte;
}

static UIColor *colorFondo(void) { return [UIColor colorWithRed:0.02 green:0.02 blue:0.03 alpha:1.0]; }
static UIColor *colorCard(void) { return [UIColor colorWithRed:0.08 green:0.08 blue:0.10 alpha:1.0]; }
static UIColor *acento(void) { return [UIColor colorWithRed:0.2 green:1.0 blue:0.5 alpha:1.0]; }
static UIColor *textoBlanco(void) { return [UIColor colorWithWhite:0.96 alpha:1.0]; }
static UIColor *textoGris(void) { return [UIColor colorWithWhite:0.50 alpha:1.0]; }

#pragma mark - Visor de texto

@interface TextViewVC : UIViewController
@property (nonatomic, strong) NSString *ruta;
@end

@implementation TextViewVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = colorFondo();
    self.title = self.ruta.lastPathComponent;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    UITextView *tv = [[UITextView alloc] initWithFrame:self.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.selectable = YES;
    tv.textColor = textoBlanco();
    tv.backgroundColor = colorFondo();
    tv.font = [UIFont fontWithName:@"Menlo" size:11];
    tv.contentInset = UIEdgeInsetsMake(10, 10, 10, 10);
    [self.view addSubview:tv];

    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:self.ruta error:nil];
    unsigned long long size = [[attrs objectForKey:@"NSFileSize"] unsignedLongLongValue];

    if (size > 2 * 1024 * 1024) {
        tv.text = [NSString stringWithFormat:@"(archivo demasiado grande: %@)", fmtSize(size)];
        tv.textColor = [UIColor colorWithRed:0.95 green:0.08 blue:0.10 alpha:1.0];
    } else {
        NSData *d = [NSData dataWithContentsOfFile:self.ruta];
        NSString *s = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
        tv.text = s ?: [NSString stringWithFormat:@"(binario, %@)", fmtSize(size)];
        if (!s) tv.textColor = textoGris();
    }
}
@end

#pragma mark - Navegador de carpetas

@interface FileBrowserVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) NSString *ruta;
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, strong) UITableView *tv;
@property (nonatomic, assign) int64_t handle; // mantiene viva la sandbox extension
@end

@implementation FileBrowserVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = colorFondo();
    self.title = self.ruta.lastPathComponent;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    // Consumimos la extensión para poder leer este directorio
    self.handle = consumirExtension(self.ruta);

    self.tv = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tv.backgroundColor = colorFondo();
    self.tv.separatorColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    self.tv.separatorInset = UIEdgeInsetsMake(0, 15, 0, 15);
    self.tv.dataSource = self;
    self.tv.delegate = self;
    [self.view addSubview:self.tv];
    [self recargar];
}

- (void)dealloc {
    if (self.handle > 0) worse_query_release(self.handle);
}

- (void)recargar {
    NSMutableArray *dirs = [NSMutableArray new], *files = [NSMutableArray new];
    NSArray *all = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.ruta error:nil];
    for (NSString *n in [all sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        BOOL isDir = NO;
        [[NSFileManager defaultManager] fileExistsAtPath:[self.ruta stringByAppendingPathComponent:n] isDirectory:&isDir];
        if (isDir) { [dirs addObject:n]; } else { [files addObject:n]; }
    }
    NSMutableArray *fin = [NSMutableArray new];
    if (![self.ruta isEqualToString:@"/"]) [fin addObject:@".."];
    [fin addObjectsFromArray:dirs];
    [fin addObjectsFromArray:files];
    self.items = fin;
    [self.tv reloadData];
}

- (BOOL)esDir:(NSString *)n {
    BOOL isDir = NO;
    [[NSFileManager defaultManager] fileExistsAtPath:[self.ruta stringByAppendingPathComponent:n] isDirectory:&isDir];
    return isDir;
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.items.count; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"];
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
        c.backgroundColor = UIColor.clearColor;
        UIView *bg = [[UIView alloc] init];
        bg.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1.0];
        c.selectedBackgroundView = bg;
    }
    NSString *n = self.items[ip.row];
    c.textLabel.text = n;
    c.textLabel.font = [UIFont fontWithName:@"Menlo" size:13];
    c.detailTextLabel.font = [UIFont fontWithName:@"Menlo" size:10];
    c.detailTextLabel.textColor = textoGris();

    if ([n isEqualToString:@".."]) {
        ponerIcono(c, @"arrow.uturn.left", textoGris());
        c.textLabel.textColor = textoGris();
        c.detailTextLabel.text = @"subir";
        c.accessoryType = UITableViewCellAccessoryNone;
    } else if ([self esDir:n]) {
        ponerIcono(c, @"folder.fill", [UIColor colorWithRed:0.2 green:0.7 blue:1.0 alpha:1.0]);
        c.textLabel.textColor = textoBlanco();
        c.detailTextLabel.text = @"carpeta";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        ponerIcono(c, @"doc.fill", textoGris());
        c.textLabel.textColor = textoBlanco();
        NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:[self.ruta stringByAppendingPathComponent:n] error:nil];
        c.detailTextLabel.text = fmtSize([[a objectForKey:@"NSFileSize"] unsignedLongLongValue]);
        c.accessoryType = UITableViewCellAccessoryNone;
    }
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSString *n = self.items[ip.row];
    if ([n isEqualToString:@".."]) { [self.navigationController popViewControllerAnimated:YES]; return; }
    NSString *full = [self.ruta stringByAppendingPathComponent:n];
    if ([self esDir:n]) {
        FileBrowserVC *fb = [FileBrowserVC new];
        fb.ruta = full;
        [self.navigationController pushViewController:fb animated:YES];
    } else {
        TextViewVC *tv = [TextViewVC new];
        tv.ruta = full;
        [self.navigationController pushViewController:tv animated:YES];
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO; // solo lectura
}
@end

#pragma mark - Pantalla principal (Explorador)

@interface ViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UITableView *tv;
@property (nonatomic, strong) UITextField *campo;
@property (nonatomic, copy) NSArray<NSString *> *identificadores;
@property (nonatomic, copy) NSArray<NSString *> *coincidencias;
@property (nonatomic, strong) UILabel *vacioLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *rutasPorBundle;
@property (nonatomic, assign) BOOL escaneando;
@end

@implementation ViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = colorFondo();
    self.title = @"Explorar";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;

    UIBarButtonItem *refreshBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"] style:UIBarButtonItemStylePlain target:self action:@selector(cargarApps)];
    refreshBtn.tintColor = acento();
    self.navigationItem.rightBarButtonItems = @[refreshBtn];

    self.tv = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tv.backgroundColor = colorFondo();
    self.tv.separatorColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    self.tv.separatorInset = UIEdgeInsetsMake(0, 15, 0, 15);
    self.tv.dataSource = self;
    self.tv.delegate = self; // ahora sí seleccionable

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 60)];
    header.backgroundColor = colorFondo();

    self.campo = [[UITextField alloc] initWithFrame:CGRectMake(12, 10, header.bounds.size.width - 24, 40)];
    self.campo.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.campo.placeholder = @"Buscar por identificador";
    self.campo.backgroundColor = colorCard();
    self.campo.layer.cornerRadius = 12;
    self.campo.layer.borderWidth = 1;
    self.campo.layer.borderColor = [UIColor colorWithWhite:0.20 alpha:1.0].CGColor;
    self.campo.textColor = textoBlanco();
    self.campo.font = [UIFont fontWithName:@"Menlo" size:12];
    self.campo.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.campo.autocorrectionType = UITextAutocorrectionTypeNo;
    self.campo.returnKeyType = UIReturnKeyDone;
    self.campo.delegate = self;
    self.campo.clearButtonMode = UITextFieldViewModeWhileEditing;
    [self.campo addTarget:self action:@selector(filtrarApps) forControlEvents:UIControlEventEditingChanged];

    UIImageView *lupa = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 24, 20)];
    lupa.image = [[UIImage systemImageNamed:@"magnifyingglass"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    lupa.tintColor = textoGris();
    lupa.contentMode = UIViewContentModeCenter;
    self.campo.leftView = lupa;
    self.campo.leftViewMode = UITextFieldViewModeAlways;
    [header addSubview:self.campo];
    self.tv.tableHeaderView = header;
    [self.view addSubview:self.tv];

    self.vacioLabel = [[UILabel alloc] initWithFrame:CGRectMake(30, 150, self.view.bounds.size.width - 60, 120)];
    self.vacioLabel.numberOfLines = 0;
    self.vacioLabel.textAlignment = NSTextAlignmentCenter;
    self.vacioLabel.textColor = textoGris();
    self.vacioLabel.font = [UIFont fontWithName:@"Menlo" size:12];
    self.vacioLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.vacioLabel.text = @"Sin coincidencias";
    self.vacioLabel.hidden = YES;
    [self.view addSubview:self.vacioLabel];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.spinner.color = acento();
    self.spinner.center = self.view.center;
    self.spinner.hidesWhenStopped = YES;
    self.spinner.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:self.spinner];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.rutasPorBundle.count == 0) [self cargarApps];
}

- (void)cargarApps {
    if (self.escaneando) return;
    self.escaneando = YES;

    if (!self.rutasPorBundle) self.rutasPorBundle = [NSMutableDictionary dictionary];

    // Lo único que sabemos sin escanear: nosotros mismos
    NSString *propio = NSBundle.mainBundle.bundleIdentifier;
    if (propio.length) {
        self.identificadores = @[propio];
        [self filtrarApps];
    }

    [self.spinner startAnimating];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary<NSString *, NSString *> *mapa = [NSMutableDictionary dictionary];
        NSFileManager *fm = [NSFileManager defaultManager];

        // Inode de referencia: mucho mejor que un 500000 fijo
        uint64_t maxInode = 200000;
        NSURL *tmp = [fm.temporaryDirectory URLByAppendingPathComponent:
                      [NSString stringWithFormat:@".base_%@", NSUUID.UUID.UUIDString]];
        [@"x" writeToURL:tmp atomically:YES encoding:NSUTF8StringEncoding error:nil];
        struct stat st;
        if (stat(tmp.path.fileSystemRepresentation, &st) == 0) {
            maxInode = st.st_ino + 20000;
        }
        [fm removeItemAtURL:tmp error:nil];

        NSArray<NSString *> *raices = @[
            @"/private/var/mobile/Containers/Data/Application",
            @"/private/var/mobile/Containers/Shared/AppGroup"
        ];

        for (NSString *raiz in raices) {
            NSArray<NSString *> *rutas = pathleak(raiz, maxInode) ?: @[];
            NSLog(@"pathleak %@ -> %lu rutas", raiz, (unsigned long)rutas.count);

            for (NSString *ruta in rutas) {
                int64_t h = worse_query(ruta, kAppGroup, false, false);
                if (h <= 0) continue;

                NSString *bid = nil;

                // 1) xattr
                char buf[512];
                ssize_t len = getxattr(ruta.fileSystemRepresentation,
                                       "com.apple.containermanager.identifier",
                                       buf, sizeof(buf) - 1, 0, 0);
                if (len > 0) {
                    buf[len] = 0;
                    bid = [NSString stringWithUTF8String:buf];
                }

                // 2) fallback: plist de metadatos
                if (!bid.length) {
                    NSString *plist = [ruta stringByAppendingPathComponent:
                                       @".com.apple.mobile_container_manager.metadata.plist"];
                    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:plist];
                    bid = meta[@"MCMMetadataIdentifier"];
                }

                if ([bid isKindOfClass:NSString.class] && bid.length) {
                    if (!mapa[bid]) mapa[bid] = ruta;
                }

                worse_query_release(h);
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [self.spinner stopAnimating];
            self.escaneando = NO;

            [self.rutasPorBundle addEntriesFromDictionary:mapa];

            NSMutableSet *set = [NSMutableSet setWithArray:mapa.allKeys];
            if (propio.length) [set addObject:propio];

            self.identificadores = [set.allObjects sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
            [self filtrarApps];

            NSLog(@"Bundle IDs encontrados: %lu", (unsigned long)self.identificadores.count);
        });
    });
}

- (void)filtrarApps {
    NSString *consulta = [self.campo.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (consulta.length) {
        NSPredicate *filtro = [NSPredicate predicateWithFormat:@"SELF CONTAINS[cd] %@", consulta];
        self.coincidencias = [self.identificadores filteredArrayUsingPredicate:filtro];
    } else {
        self.coincidencias = self.identificadores;
    }
    self.title = [NSString stringWithFormat:@"Explorar (%lu)", (unsigned long)self.coincidencias.count];
    self.vacioLabel.hidden = self.coincidencias.count > 0;
    [self.tv reloadData];
}

- (BOOL)textFieldShouldReturn:(UITextField *)campo {
    [campo resignFirstResponder];
    return YES;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.coincidencias.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *celda = [tableView dequeueReusableCellWithIdentifier:@"app"];
    if (!celda) {
        celda = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"app"];
        celda.backgroundColor = UIColor.clearColor;
        celda.textLabel.textColor = acento();
        celda.textLabel.font = [UIFont fontWithName:@"Menlo" size:13];
        celda.detailTextLabel.textColor = textoGris();
        celda.detailTextLabel.font = [UIFont fontWithName:@"Menlo" size:10];
        celda.detailTextLabel.text = @"Toca para explorar contenedor";
        ponerIcono(celda, @"app.fill", acento());
        celda.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    celda.textLabel.text = self.coincidencias[indexPath.row];
    return celda;
}

#pragma mark - Integración del motor al seleccionar una app

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *bundleID = self.coincidencias[indexPath.row];
    [self abrirContenedorDeApp:bundleID];
}

- (void)abrirContenedorDeApp:(NSString *)bundleID {
    NSString *ruta = self.rutasPorBundle[bundleID];
    if (!ruta.length) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Sin contenedor"
            message:[NSString stringWithFormat:@"No se resolvió la ruta de %@.", bundleID]
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    FileBrowserVC *fb = [FileBrowserVC new];
    fb.ruta = ruta;
    [self.navigationController pushViewController:fb animated:YES];
}

@end
