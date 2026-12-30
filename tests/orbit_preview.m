#import <ScreenSaver/ScreenSaver.h>
#import <AppKit/AppKit.h>
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) return 1;
        [NSApplication sharedApplication];
        NSBundle *bundle=[NSBundle bundleWithPath:@(argv[1])];
        Class cls=bundle.principalClass;
        if (![cls isSubclassOfClass:ScreenSaverView.class]) return 2;
        NSRect frame=NSMakeRect(0,0,1200,700);
        ScreenSaverView *view=[[cls alloc] initWithFrame:frame isPreview:YES];
        if (!view) return 3;
        if (![view hasConfigureSheet] || ![view configureSheet]) return 5;
        [view startAnimation];
        NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:frame];
        for (int i=0;i<2;i++) {
            if(i) [NSThread sleepForTimeInterval:3.1];
            [view animateOneFrame];
            [view cacheDisplayInRect:frame toBitmapImageRep:bitmap];
        }
        [view stopAnimation];
        NSData *data=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (![data writeToFile:@(argv[2]) atomically:YES]) return 4;
        printf("Loaded and rendered %s\n",bundle.bundleIdentifier.UTF8String);
    }
}
