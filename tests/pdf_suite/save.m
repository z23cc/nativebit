@import Quartz;
#import <AppKit/AppKit.h>
NSPrintOperation *nb_pdf_operation(NSData *, NSPrintInfo *);
int main(int argc,char **argv) {
  @autoreleasepool {
    if(argc!=3 || ![NSProcessInfo.processInfo.environment[@"GITHUB_ACTIONS"] isEqual:@"true"]) return 1;
    [NSApplication sharedApplication];
    NSURL *target=[NSURL fileURLWithPath:@(argv[2])];
    NSPrintInfo *info=NSPrintInfo.sharedPrintInfo.copy;
    info.jobDisposition=NSPrintSaveJob;
    info.dictionary[NSPrintJobSavingURL]=target;
    NSPrintOperation *op=nb_pdf_operation([NSData dataWithContentsOfFile:@(argv[1])],info);
    op.showsPrintPanel=NO;
    op.showsProgressPanel=NO;
    if (![op.printInfo.jobDisposition isEqual:NSPrintSaveJob] ||
        ![op.printInfo.dictionary[NSPrintJobSavingURL] isEqual:target] ||
        op.showsPrintPanel || op.showsProgressPanel || ![op runOperation]) return 2;
    PDFDocument *pdf=[[PDFDocument alloc] initWithURL:target];
    return pdf.pageCount==2 ? 0 : 3;
  }
}
