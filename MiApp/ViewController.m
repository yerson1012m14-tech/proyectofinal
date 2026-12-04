#import "ViewController.h"

@protocol XFExploreApplicationInfo <NSObject>
- (NSString *)applicationIdentifier;
@end

@protocol XFExploreWorkspace <NSObject>
+ (instancetype)defaultWorkspace;
- (NSArray<id<XFExploreApplicationInfo>> *)allApplications;
@end

static void ponerIcono(UITableViewCell *c, NSString *nombre, UIColor *tinte) {
    c.imageView.image = [[UIImage systemImageNamed:nombre] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    c.imageView.tintColor = tinte;
}

static UIColor *colorFondo(void) { return [UIColor colorWithRed:0.02 green:0.02 blue:0.03 alpha:1.0]; }
static UIColor *colorCard(void) { return [UIColor colorWithRed:0.08 green:0.08 blue:0.10 alpha:1.0]; }
static UIColor *acento(void) { return [UIColor colorWithRed:0.2 green:1.0 blue:0.5 alpha:1.0]; }
static UIColor *textoBlanco(void) { return [UIColor colorWithWhite:0.96 alpha:1.0]; }
static UIColor *textoGris(void) { return [UIColor colorWithWhite:0.50 alpha:1.0]; }

@interface ViewController () <UITableViewDataSource, UITextFieldDelegate>
@property (nonatomic, strong) UITableView *tv;
@property (nonatomic, strong) UITextField *campo;
@property (nonatomic, copy) NSArray<NSString *> *identificadores;
@property (nonatomic, copy) NSArray<NSString *> *coincidencias;
@property (nonatomic, strong) UILabel *vacioLabel;
@end

@implementation ViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = colorFondo();
    self.title = @"Explorar";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;

    UIBarButtonItem *refreshBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"] style:UIBarButtonItemStylePlain target:self action:@selector(cargarApps)];
    refreshBtn.tintColor = acento();

    UIBarButtonItem *rootBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"] style:UIBarButtonItemStylePlain target:nil action:NULL];
    rootBtn.enabled = NO;
    rootBtn.accessibilityLabel = @"Carpetas";

    self.navigationItem.rightBarButtonItems = @[refreshBtn, rootBtn];

    self.tv = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tv.backgroundColor = colorFondo();
    self.tv.separatorColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    self.tv.separatorInset = UIEdgeInsetsMake(0, 15, 0, 15);
    self.tv.dataSource = self;
    self.tv.allowsSelection = NO;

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

}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self cargarApps];
}

- (void)cargarApps {
    NSMutableSet<NSString *> *identificadores = [NSMutableSet set];
    NSString *propio = NSBundle.mainBundle.bundleIdentifier;
    if (propio.length) [identificadores addObject:propio];

    @try {
        Class<XFExploreWorkspace> clase = (Class<XFExploreWorkspace>)NSClassFromString(@"LSApplicationWorkspace");
        if ([clase respondsToSelector:@selector(defaultWorkspace)]) {
            id<XFExploreWorkspace> workspace = [clase defaultWorkspace];
            if ([workspace respondsToSelector:@selector(allApplications)]) {
                for (id<XFExploreApplicationInfo> app in [workspace allApplications]) {
                    if (![app respondsToSelector:@selector(applicationIdentifier)]) continue;
                    NSString *identificador = [app applicationIdentifier];
                    if ([identificador isKindOfClass:NSString.class] &&
                        identificador.length && ![identificador hasPrefix:@"com.apple."]) {
                        [identificadores addObject:identificador];
                    }
                }
            }
        }
    } @catch (NSException *exception) {
        // Algunas versiones de iOS restringen la lista. El identificador propio sigue disponible.
    }
    self.identificadores = [identificadores.allObjects sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    [self filtrarApps];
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
        celda.detailTextLabel.text = @"Identificador de la app";
        ponerIcono(celda, @"app.fill", acento());
    }
    celda.textLabel.text = self.coincidencias[indexPath.row];
    return celda;
}

@end
