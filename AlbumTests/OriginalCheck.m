// SPDX-License-Identifier: GPL-3.0-or-later
// Synthetic images and a local document receiver. No account or network.
#import "PVOriginal.m"
static BOOL allowed;
@interface ZCFPickerConfig : NSObject <PVAlbumConfig>
@end
@implementation ZCFPickerConfig
+ (BOOL)canSendOriginal { return allowed; }
@end
static __weak UIViewController *current;
static NSString *thread;
@implementation PVChat
+ (UIViewController *)current { return current; }
+ (NSString *)threadId { return thread; }
+ (NSString *)displayName { return @"Test"; }
@end
@implementation PVBookUI
+ (void)toast:(NSString *)s {}
@end
@interface Receiver : UIViewController <PVDocumentTarget>
@property(nonatomic,strong) NSArray *received;
@property(nonatomic,copy) void (^didShow)(UIViewController *);
@end
@implementation Receiver
- (void)presentViewController:(UIViewController *)next animated:(BOOL)anim completion:(void (^)(void))done {
    NSLog(@"Presenting %@ from %@",NSStringFromClass(next.class),NSStringFromClass(self.class));
    [super presentViewController:next animated:anim completion:^{
        if (done) done();
        if (self.didShow) self.didShow(next);
    }];
}
- (void)didPickDocumentAtURLs:(NSArray *)urls { self.received = urls; }
@end

static void result(NSString *text) {
    [text writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/result"]
           atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
#define CHECK(x) if (!(x)) { result([NSString stringWithFormat:@"FAIL %d: %s",__LINE__,#x]); return; }
static void exercise(Receiver *chat) {
    allowed = NO; CHECK([PVOriginal albumQuality] == 1);
    allowed = YES; CHECK([PVOriginal albumQuality] == 2);
    allowed = NO; CHECK([PVOriginal albumQuality] == 1);
    current = chat;
    thread = @"chat-A";
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(180,120)];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.systemOrangeColor setFill]; [ctx fillRect:CGRectMake(0,0,180,120)];
        [UIColor.systemBlueColor setFill]; [ctx fillRect:CGRectMake(15,30,100,70)];
    }];
    NSData *png = UIImagePNGRepresentation(img);
    NSData *jpeg = UIImageJPEGRepresentation(img,.97);
    NSURL *input = PVOriginalFolder();
    NSURL *a = [input URLByAppendingPathComponent:@"a.tmp"];
    NSURL *b = [input URLByAppendingPathComponent:@"b.jpg"];
    CHECK([png writeToURL:a atomically:YES] && [jpeg writeToURL:b atomically:YES]);
    PVOriginal *job = [PVOriginal new];
    job.chat = chat; job.thread = thread;
    job.folder = PVOriginalFolder();
    NSURL *one = PVStoreOriginal(a,@"A.png",job.folder,NO);
    NSURL *two = PVStoreOriginal(a,@"A.png",job.folder,NO);
    NSURL *three = PVStoreOriginal(b,@"../ảnh.jpg",job.folder,YES);
    CHECK(one && two && three && ![one isEqual:two]);
    CHECK([three.path.stringByDeletingLastPathComponent isEqual:job.folder.path]);
    NSLog(@"Filename %@, JPEG type %@", three.lastPathComponent, [UTType typeWithFilenameExtension:three.pathExtension]);
    CHECK([three.lastPathComponent.stringByDeletingPathExtension.precomposedStringWithCanonicalMapping isEqual:@"ảnh"]);
    CHECK([[UTType typeWithFilenameExtension:three.pathExtension] isEqual:UTTypeJPEG]);
    CHECK([[NSData dataWithContentsOfURL:one] isEqual:png]);
    CHECK([[NSData dataWithContentsOfURL:two] isEqual:png]);
    CHECK([[NSData dataWithContentsOfURL:three] isEqual:jpeg]);
    CHECK(![NSFileManager.defaultManager fileExistsAtPath:b.path]);
    CHECK([@"not an image" writeToURL:b atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    CHECK(!PVStoreOriginal(b,@"invalid.jpg",job.folder,NO));
    CHECK(!PVStoreOriginal(nil,nil,job.folder,NO));
    job.files = [@[one,two,three] mutableCopy];
    thread = @"chat-B";
    [job send]; CHECK(!chat.received && !job.handedOff);
    thread = @"chat-A";
    job.cancelled = YES;
    [job send]; CHECK(!chat.received && !job.handedOff);
    job.cancelled = NO;
    [job send]; CHECK(job.handedOff && [job.files isEqual:chat.received]);
    chat.received = nil;
    [job send]; CHECK(!chat.received);
    PVDiscardOriginals(input);
    PVDiscardOriginals(job.folder);
    PHPickerConfiguration *config = [PVOriginal pickerConfiguration];
    CHECK(config.selectionLimit == 10);
    CHECK(config.preferredAssetRepresentationMode == PHPickerConfigurationAssetRepresentationModeCurrent);
    NSLog(@"PASS zCloud HD/original/HD and original file integrity checks");
    chat.didShow = ^(UIViewController *shown) {
        NSLog(@"Presented %@, on screen %d",NSStringFromClass(shown.class),shown.viewIfLoaded.window != nil);
        CHECK([shown isKindOfClass:PHPickerViewController.class]);
        CHECK(shown.viewIfLoaded.window);
        CHECK([((PHPickerViewController *)shown).delegate isKindOfClass:PVOriginal.class]);
        result(@"PASS zCloud HD/original/HD, exact PNG/JPEG bytes, duplicate filenames, invalid images, target switch, cancellation, single handoff, picker on screen");
    };
    CHECK(!chat.presentedViewController);
    [PVOriginal offerFrom:chat];
}
@interface Fixture : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation Fixture
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    Receiver *chat = [Receiver new];
    self.window.rootViewController = chat;
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{ exercise(chat); });
    return YES;
}
@end
int main(int argc,char **argv) {
    @autoreleasepool { return UIApplicationMain(argc,argv,nil,NSStringFromClass(Fixture.class)); }
}
