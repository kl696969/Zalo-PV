// SPDX-License-Identifier: GPL-3.0-or-later
// Standalone UIKit fixtures. No app binary, device data, calls or messaging.
#import "PVSurfaces.m"
#import "PVStyle.m"
static __weak UIWindow *testWindow;
UIViewController *PVBizTop(void) { return testWindow.rootViewController; }
void PVLog(NSString *fmt, ...) {}
BOOL PVUHasMessageSound(void) { return NO; }
void PVUChooseMessageSound(UIViewController *vc, void (^done)(void)) {}
dispatch_queue_t PVAudioQueue(void) { return dispatch_get_main_queue(); }
BOOL PVCallNear(void) { return NO; }
CGFloat PVPageInset(UITableView *table) { return 0; }
@implementation PVBookUI
+ (void)toast:(NSString *)message {}
@end
#define BOX(Name,Base) @interface Name : Base @end @implementation Name @end
BOX(KBChatInputComponentView,UIView)
BOX(KBToolbarView,UIView)
BOX(BaseChatTVC,UIViewController)
BOX(UXNavigationBar,UINavigationBar)
BOX(_ZDSNavigationBarContentView,UIView)
BOX(_ZDSNavigationBarBackgroundView,UIView)
BOX(HPGrowingTextView,UIView)
BOX(MyTextView,UIView)
BOX(HPTextViewInternal,UITextView)
BOX(ZaloCallViewController,UIViewController)
BOX(ZACallbackgroundView,UIView)
// Chat rows as Zalo builds them: the row owns the button, the button gets the picture.
@interface MenuButton : UIButton @end
@implementation MenuButton
- (void)setBackgroundImage:(UIImage *)image forState:(UIControlState)state { [super setBackgroundImage:PVGlassBubbleImage(self,image,state) forState:state]; }
@end
@interface ALMessageTableItemCell : UIView
@property(nonatomic,strong) MenuButton *menuButton;
@end
@implementation ALMessageTableItemCell
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) { _menuButton = [[MenuButton alloc] initWithFrame:CGRectMake(120,4,200,60)]; [self addSubview:_menuButton]; }
    return self;
}
@end
BOX(ALGroupStickerTableItemCell,ALMessageTableItemCell)
@interface BubbleSettings : NSObject
@property(nonatomic) UIEdgeInsets edgeInsets;
@end
@implementation BubbleSettings @end
static UIView *glassOf(UIView *button) {
    for (UIView *v in button.subviews) if ([NSStringFromClass(v.class) isEqualToString:@"PVGlassLook"]) return v;
    return nil;
}
static NSString *bubbles(UIWindow *w, UIImage *picture) {
    UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0,0,340,300)];
    page.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [w addSubview:page];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:PVGlassBubbleKey];
    BubbleSettings *settings = [BubbleSettings new];
    settings.edgeInsets = UIEdgeInsetsMake(0,0,0,6);
    ALMessageTableItemCell *text = [[ALMessageTableItemCell alloc] initWithFrame:CGRectMake(0,0,340,70)];
    ALGroupStickerTableItemCell *sticker = [[ALGroupStickerTableItemCell alloc] initWithFrame:CGRectMake(0,80,340,70)];
    [page addSubview:text]; [page addSubview:sticker];
    PVGlassBubblePlan(settings);
    [text.menuButton setBackgroundImage:picture forState:UIControlStateNormal];
    PVGlassBubblePlan(nil);
    PVGlassBubbleCell(text); PVGlassBubbleCell(sticker);
    NSString *wrong = nil;
    UIView *glass = glassOf(text.menuButton);
    if (!glass || fabs(glass.frame.size.width-194) > .5) wrong = @"text bubble";
    else if (glassOf(sticker.menuButton)) wrong = @"glass around a sticker";
    // A sticker that answers a message does have a bubble; reused without one, it loses it.
    [sticker.menuButton setBackgroundImage:picture forState:UIControlStateNormal];
    PVGlassBubbleCell(sticker);
    if (!wrong && !glassOf(sticker.menuButton)) wrong = @"answering sticker";
    [sticker.menuButton setBackgroundImage:nil forState:UIControlStateNormal];
    PVGlassBubbleReuse(sticker); PVGlassBubbleCell(sticker);
    if (!wrong && glassOf(sticker.menuButton)) wrong = @"reused sticker";
    UIView *heart = [[UIView alloc] initWithFrame:CGRectMake(0,0,24,24)];
    heart.layer.borderWidth = 2; heart.layer.borderColor = UIColor.blackColor.CGColor;
    UIView *story = [[UIView alloc] initWithFrame:CGRectMake(0,0,24,24)];
    story.layer.borderWidth = 2; story.layer.borderColor = UIColor.systemBlueColor.CGColor;
    dropRings(heart,1); dropRings(story,1);
    if (!wrong && (heart.layer.borderWidth > 0 || story.layer.borderWidth < 2)) wrong = @"rings";
    [page removeFromSuperview];
    return wrong;
}
static void result(NSString *s) {
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/result"];
    [s writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
#define EXPECT(x) if (!(x)) { result([NSString stringWithFormat:@"FAIL line %d: %s",__LINE__,#x]); return; }
static void later(double delay, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),block);
}
static int panes(UIView *v) {
    int count = 0;
    for (UIView *child in v.subviews)
        if ([child.accessibilityIdentifier isEqual:@"PVComposerBackground"] && !child.userInteractionEnabled) count++;
    return count;
}
static void calls(UIWindow *w, UIImage *picture) {
    UIViewController *chat = [UIViewController new];
    w.rootViewController = chat;
    PVStyleEngine *e = [PVStyleEngine new];
    e.phase = PVIncoming; e.pendingPicture = picture;
    [e placePicture];
    EXPECT(!e.wall && e.pendingPicture);
    NSString *wrong = bubbles(w,picture);
    if (wrong) { result([@"FAIL bubbles: " stringByAppendingString:wrong]); return; }
    ZaloCallViewController *call = [ZaloCallViewController new];
    UIViewController *container = [UIViewController new];
    w.rootViewController = container;
    [container addChildViewController:call];
    call.view.frame = container.view.bounds;
    [container.view addSubview:call.view];
    [call didMoveToParentViewController:container];
    UIView *blue = [[ZACallbackgroundView alloc] initWithFrame:call.view.bounds];
    blue.backgroundColor = UIColor.systemBlueColor;
    [call.view addSubview:blue];
    UIButton *answer = [UIButton buttonWithType:UIButtonTypeSystem];
    answer.frame = CGRectMake(25,180,80,64);
    [call.view addSubview:answer];
    [w layoutIfNeeded]; [e placePicture];
    EXPECT(e.wall && e.wall.superview == blue && !e.wall.userInteractionEnabled);
    EXPECT([call.view hitTest:answer.center withEvent:nil] == answer);
    e.phase = PVConnected;
    call.view.frame = CGRectMake(10,50,110,55);
    [e placePicture];
    EXPECT(!e.wall.superview);
    w.rootViewController = chat;
    [e placePicture];
    EXPECT(!e.wall.superview);
    w.rootViewController = container;
    call.view.frame = container.view.bounds; [w layoutIfNeeded];
    [e placePicture];
    EXPECT(e.wall.superview == blue && blue.subviews.count == 1);
    [e clear]; EXPECT(!e.wall && !blue.subviews.count);
    result(@"PASS native chat glass above video x10, 2 toolbar fills restored, matching header/list crop, loop boundary, editor, keyboard, focus, native touch, resize, replacement, restore, 10 wallpaper cycles, moving video, call-only background, minimize, return and end");
}
static void video(UIWindow *w, UIViewController *chat) {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"test" withExtension:@"mp4"];
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(100,100)] imageWithActions:^(UIGraphicsImageRendererContext *c){
        [UIColor.yellowColor setFill]; UIRectFill(CGRectMake(0,0,100,100));
    }];
    PVLoopWallView *wall = [[PVLoopWallView alloc] initWithVideo:url poster:image soften:NO];
    wall.frame = chat.view.bounds;
    [chat.view insertSubview:wall atIndex:0];
    objc_setAssociatedObject(wall,&screenWallKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PVWallSlice *list = [[PVWallSlice alloc] initWithPicture:image soften:NO];
    // Narrower than 95% of the page: a wider one starts at the page's own edge on purpose.
    list.frame = CGRectMake(16,112,chat.view.bounds.size.width-32,265);
    [chat.view addSubview:list]; [list align];
    UIImageView *listPicture = (id)list.subviews.firstObject;
    AVPlayerLayer *listLayer = (id)listPicture.layer.sublayers.firstObject;
    EXPECT([listLayer isKindOfClass:AVPlayerLayer.class] && listLayer.player == wall.wallPlayer);
    EXPECT(CGRectEqualToRect([listPicture convertRect:listPicture.bounds toView:wall],wall.bounds));
    PVWallSlice *head = [[PVWallSlice alloc] initWithPicture:image soften:YES];
    head.header = YES; head.chatOnly = YES;
    head.frame = CGRectMake(12,20,chat.view.bounds.size.width-24,100);
    covers = NSHashTable.weakObjectsHashTable;
    [covers addObject:head];
    [chat.view addSubview:head];
    bindChatPlayer(chat,wall);
    for (int i=0;i<10;i++) {
        [head removeFromSuperview]; [chat.view addSubview:head]; [head align];
    }
    UIImageView *poster = (id)head.subviews.firstObject;
    AVPlayerLayer *layer = (id)poster.layer.sublayers.firstObject;
    EXPECT([layer isKindOfClass:AVPlayerLayer.class] && layer.player == wall.wallPlayer);
    EXPECT(!head.userInteractionEnabled && CGRectEqualToRect(layer.frame,poster.bounds));
    EXPECT(CGRectEqualToRect([poster convertRect:poster.bounds toView:wall],wall.bounds));
    later(2,^{
        EXPECT(listLayer.readyForDisplay);
        EXPECT(layer.readyForDisplay && layer.player.rate > 0);
        double t = CMTimeGetSeconds(layer.player.currentTime);
        later(.6,^{
            EXPECT(CMTimeGetSeconds(layer.player.currentTime) > t+.1);
            AVPlayerItem *first = layer.player.currentItem;
            EXPECT(CMTimeGetSeconds(first.duration) < 4.1);
            later(3.2,^{
                EXPECT(layer.player.currentItem != first && layer.readyForDisplay && listLayer.readyForDisplay);
                EXPECT(CMTimeGetSeconds(layer.player.currentTime) > .1 && layer.player.rate > 0);
                [head removeFromSuperview]; EXPECT(!layer.player);
                [list removeFromSuperview]; EXPECT(!listLayer.player);
                [wall stopLoop];
                calls(w,image);
            });
        });
    });
}
static void exercise(UIWindow *w) {
    UIViewController *chat = [BaseChatTVC new];
    UINavigationController *nav = [[UINavigationController alloc] initWithNavigationBarClass:UXNavigationBar.class toolbarClass:nil];
    [nav setViewControllers:@[chat] animated:NO];
    w.rootViewController = nav; [w layoutIfNeeded];
    [prefs() setBool:YES forKey:PVGlassHeaderKey];
    [prefs() setBool:YES forKey:@"pvx.appwall"];
    UINavigationBar *bar = nav.navigationBar;
    UIView *bg = [[_ZDSNavigationBarBackgroundView alloc] initWithFrame:bar.bounds];
    UIView *content = [[_ZDSNavigationBarContentView alloc] initWithFrame:bar.bounds];
    [bar addSubview:content]; PVGlassChatBar(chat);
    UIView *glass = nil;
    for (UIView *v in bar.subviews) if ([v.accessibilityIdentifier isEqual:@"PVChatHeaderGlass"]) glass = v;
    EXPECT(glass && !glass.hidden && !glass.userInteractionEnabled);
    for (int i=0; i<10; ++i) {
        [bar insertSubview:bg belowSubview:content];
        PVXHeaderLayout(bg);
        EXPECT([bar.subviews indexOfObject:glass]+1 == [bar.subviews indexOfObject:content]);
        EXPECT([bar.subviews indexOfObject:bg] < [bar.subviews indexOfObject:glass]);
    }
    EXPECT([glass.subviews.firstObject isKindOfClass:UIVisualEffectView.class]);
    [prefs() setBool:YES forKey:PVComposerGlassKey];
    UIView *wrapper = [[KBChatInputComponentView alloc] initWithFrame:CGRectMake(0,145,310,115)];
    UIView *part = [[KBToolbarView alloc] initWithFrame:wrapper.bounds];
    wrapper.backgroundColor = part.backgroundColor = UIColor.blackColor;
    [wrapper addSubview:part]; [chat.view addSubview:wrapper];
    UIView *field = [[HPGrowingTextView alloc] initWithFrame:CGRectMake(15,5,258,38)];
    field.backgroundColor = UIColor.whiteColor;
    [part addSubview:field];
    UIView *shell = [[MyTextView alloc] initWithFrame:field.bounds];
    [field addSubview:shell];
    UITextView *editor = [[HPTextViewInternal alloc] initWithFrame:shell.bounds];
    editor.backgroundColor = UIColor.blackColor;
    editor.text = @"Fixture";
    [shell addSubview:editor];
    [editor becomeFirstResponder];
    PVComposerShow(chat);
    for (int i=0;i<100;i++) PVComposerLayout(chat);
    later(.65,^{
        EXPECT([wrapper.backgroundColor isEqual:UIColor.clearColor] && [part.backgroundColor isEqual:UIColor.clearColor]);
        EXPECT(panes(part)==1 && field.subviews.firstObject == shell && editor.isFirstResponder);
        UIView *hit = [part hitTest:field.center withEvent:nil];
        EXPECT(hit == editor || [hit isDescendantOfView:editor]);
        EXPECT([editor.backgroundColor isEqual:UIColor.clearColor]);
        editor.backgroundColor = UIColor.whiteColor;
        field.frame = CGRectMake(15,5,240,74);
        [editor resignFirstResponder];
        [nav.view addSubview:wrapper];
        [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardDidHideNotification object:nil];
        later(.6,^{
            EXPECT(panes(part)==1 && CGRectEqualToRect(part.subviews.firstObject.frame,field.frame));
            EXPECT([editor.backgroundColor isEqual:UIColor.clearColor]);
            [field removeFromSuperview];
            UIView *replacement = [[HPGrowingTextView alloc] initWithFrame:CGRectMake(10,10,180,0)];
            replacement.backgroundColor = UIColor.whiteColor;
            [part addSubview:replacement];
            PVComposerLayout(chat);
            later(.1,^{
                EXPECT([wrapper.backgroundColor isEqual:UIColor.blackColor] && [part.backgroundColor isEqual:UIColor.blackColor]);
                EXPECT(!panes(part) && [editor.backgroundColor isEqual:UIColor.whiteColor]);
                EXPECT([field.backgroundColor isEqual:UIColor.whiteColor]);
                replacement.frame = CGRectMake(10,10,180,40);
                [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
                later(.2,^{
                    EXPECT(panes(part)==1);
                    PVComposerHide(chat);
                    EXPECT(!panes(part) && [replacement.backgroundColor isEqual:UIColor.whiteColor]);
                    [prefs() setBool:NO forKey:PVComposerGlassKey]; PVComposerShow(chat);
                    later(.45,^{
                        EXPECT(!panes(part) && [editor.text isEqual:@"Fixture"]);
                        PVComposerHide(chat); [wrapper removeFromSuperview]; video(w,chat);
                    });
                });
            });
        });
    });
}
extern void keepCheck(void (^done)(NSString *wrong));
@interface CheckApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation CheckApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    testWindow = self.window;
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];
    later(.5,^{ keepCheck(^(NSString *wrong) {
        if (wrong) result([@"FAIL recalled media: " stringByAppendingString:wrong]); else exercise(self.window);
    }); });
    return YES;
}
@end
int main(int argc,char **argv) { @autoreleasepool { return UIApplicationMain(argc,argv,nil,NSStringFromClass(CheckApp.class)); } }
