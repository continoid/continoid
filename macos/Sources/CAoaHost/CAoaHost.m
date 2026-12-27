#import "CAoaHost.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/IOReturn.h>
#import <IOUSBHost/IOUSBHost.h>
#import <IOUSBHost/AppleUSBDescriptorParsing.h>

// Stay below 16 KiB and end with a short USB packet at every supported bus speed.
// This avoids requesting an extra full packet on Android accessory kernels that round reads up.
static const NSUInteger packetSize = 16383;

static id property(io_service_t service, CFStringRef key) {
    // Interfaces sometimes inherit idVendor/idProduct from their USB device parent.
    return CFBridgingRelease(IORegistryEntrySearchCFProperty(service, kIOServicePlane, key, kCFAllocatorDefault,
        kIORegistryIterateRecursively | kIORegistryIterateParents));
}

static NSNumber *numberProperty(io_service_t service, CFStringRef key) {
    id value = property(service, key);
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

static BOOL accessoryProduct(NSNumber *vendor, NSNumber *product) {
    return vendor.unsignedIntValue == 0x18d1 && (product.unsignedIntValue == 0x2d00 || product.unsignedIntValue == 0x2d01);
}

// Limit vendor requests to Android manufacturers. In particular, do not probe storage,
// hubs, keyboards or other unrelated USB hardware by broadcasting vendor requests.
static BOOL androidVendor(NSNumber *vendor) {
    switch (vendor.unsignedIntValue) {
        case 0x18d1: // Google
        case 0x04e8: // Samsung
        case 0x17ef: // Lenovo
        case 0x22b8: // Motorola
        case 0x2717: // Xiaomi
        case 0x2a70: // OnePlus
        case 0x22d9: // Oppo, Realme
        case 0x12d1: // Huawei
        case 0x2d95: // Vivo
        case 0x0bb4: // HTC
        case 0x0fce: // Sony
        case 0x0502: // Acer
        case 0x0b05: // Asus
        case 0x1bbb: // TCL
        case 0x1949: // Amazon
        case 0x2e04: // HMD
        case 0x19d2: // ZTE
        case 0x0489: // Foxconn
        case 0x2ae5: // Fairphone
            return YES;
        default:
            return NO;
    }
}

/// Returns YES when `word` appears in `text` as a standalone word (not inside e.g. "hdmi" or "program").
static BOOL containsWord(NSString *text, NSString *word) {
    NSCharacterSet *alnum = [NSCharacterSet alphanumericCharacterSet];
    NSRange search = NSMakeRange(0, text.length);
    while (search.length > 0) {
        NSRange found = [text rangeOfString:word options:0 range:search];
        if (found.location == NSNotFound) return NO;
        BOOL startOK = found.location == 0 || ![alnum characterIsMember:[text characterAtIndex:found.location - 1]];
        NSUInteger end = NSMaxRange(found);
        BOOL endOK = end == text.length || ![alnum characterIsMember:[text characterAtIndex:end]];
        if (startOK && endOK) return YES;
        search.location = found.location + 1;
        search.length = text.length - search.location;
    }
    return NO;
}

/// A vendor can also sell displays, audio devices, storage and security keys. Probe only a device
/// that looks like Android by its product name or exposes the Android debugging interface.
static BOOL looksLikeAndroid(io_service_t device, NSNumber *vendor) {
    id product = property(device, CFSTR("USB Product Name"));
    if ([product isKindOfClass:NSString.class]) {
        NSString *name = [product lowercaseString];
        if ([name containsString:@"android"]) return YES;
        if (androidVendor(vendor)) {
            if (containsWord(name, @"mi")) return YES;
            // ROG is also used for ASUS storage, keyboards and other peripherals.
            if (vendor.unsignedIntValue == 0x0b05 && containsWord(name, @"rog phone")) return YES;
            for (NSString *word in @[
                @"pixel", @"nexus", @"galaxy", @"tablet", @"oneplus", @"moto",
                @"xiaomi", @"redmi", @"poco",
                @"lenovo tb", @"kindle", @"fire hd", @"realme", @"oppo",
                @"vivo", @"iqoo", @"honor", @"huawei", @"xperia",
                @"zenfone", @"nokia", @"hmd", @"nothing", @"fairphone",
                @"htc", @"tcl", @"zte"
            ]) {
                if ([name containsString:word]) return YES;
            }
        }
    }
    io_iterator_t children = IO_OBJECT_NULL;
    if (IORegistryEntryGetChildIterator(device, kIOServicePlane, &children) != KERN_SUCCESS) return NO;
    BOOL found = NO;
    io_service_t child;
    while ((child = IOIteratorNext(children))) {
        // Android's vendor-specific ADB interface uses ff/42/01. AOA does not depend on it;
        // this is only an additional identification hint on devices that already enabled ADB.
        if (IOObjectConformsTo(child, "IOUSBHostInterface") &&
            numberProperty(child, CFSTR("bInterfaceClass")).intValue == 0xff &&
            numberProperty(child, CFSTR("bInterfaceSubClass")).intValue == 0x42 &&
            numberProperty(child, CFSTR("bInterfaceProtocol")).intValue == 1) found = YES;
        IOObjectRelease(child);
    }
    IOObjectRelease(children);
    return found;
}

static NSArray<NSNumber *> *matchingIDs(BOOL interfaces) {
    io_iterator_t iterator = IO_OBJECT_NULL;
    CFMutableDictionaryRef matching = IOServiceMatching(interfaces ? "IOUSBHostInterface" : "IOUSBHostDevice");
    if (!matching || IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) != KERN_SUCCESS) return @[];
    NSMutableArray<NSNumber *> *ids = [NSMutableArray array];
    io_service_t service;
    while ((service = IOIteratorNext(iterator))) {
        NSNumber *vendor = numberProperty(service, CFSTR("idVendor"));
        NSNumber *product = numberProperty(service, CFSTR("idProduct"));
        BOOL accessory = accessoryProduct(vendor, product);
        BOOL matches = interfaces ? accessory && [numberProperty(service, CFSTR("bInterfaceNumber")) isEqualToNumber:@0]
                                  : !accessory && looksLikeAndroid(service, vendor);
        uint64_t identifier = 0;
        if (matches && IORegistryEntryGetRegistryEntryID(service, &identifier) == KERN_SUCCESS) [ids addObject:@(identifier)];
        IOObjectRelease(service);
    }
    IOObjectRelease(iterator);
    return ids;
}

NSArray<NSNumber *> *CTAOADeviceIDs(void) { return matchingIDs(NO); }
NSArray<NSNumber *> *CTAOAInterfaceIDs(void) { return matchingIDs(YES); }

static BOOL control(IOUSBHostDevice *device, uint8_t type, uint8_t request, uint16_t index, NSMutableData *data, NSUInteger *transferred) {
    IOUSBDeviceRequest command = {
        .bmRequestType = type, .bRequest = request, .wValue = 0,
        .wIndex = index, .wLength = (uint16_t)data.length,
    };
    return [device sendDeviceRequest:command data:data bytesTransferred:transferred completionTimeout:1 error:nil];
}

BOOL CTAOAStart(uint64_t registryID) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID));
    if (!service) return NO;
    IOUSBHostDevice *device = [[IOUSBHostDevice alloc] initWithIOService:service options:IOUSBHostObjectInitOptionsNone queue:nil error:nil interestHandler:nil];
    IOObjectRelease(service);
    if (!device) return NO;
    NSMutableData *version = [NSMutableData dataWithLength:2];
    NSUInteger received = 0;
    BOOL supported = control(device, 0xc0, 51, 0, version, &received) && received == 2;
    const uint8_t *bytes = version.bytes;
    supported = supported && (bytes[0] == 1 || bytes[0] == 2) && bytes[1] == 0;
    BOOL started = NO;
    if (supported) {
        // The matching manufacturer/model/version are intentionally constant across installations.
        NSArray<NSString *> *strings = @[@"Continoid", @"Continoid USB", @"Continoid wired connection", @"1", @"https://github.com/continoid/continoid", @"Continoid"];
        started = YES;
        for (NSUInteger index = 0; index < strings.count; index++) {
            const char *value = strings[index].UTF8String;
            NSMutableData *data = [NSMutableData dataWithBytes:value length:strlen(value) + 1];
            if (!control(device, 0x40, 52, (uint16_t)index, data, nil)) { started = NO; break; }
        }
        if (started) started = control(device, 0x40, 53, 0, nil, nil);
    }
    [device destroy];
    return started;
}

@implementation CTAOAChannel {
    IOUSBHostInterface *_interface;
    IOUSBHostPipe *_input;
    IOUSBHostPipe *_output;
    NSCondition *_condition;
    NSUInteger _activeIO;
    BOOL _closed;
    BOOL _destroyed;
}

- (nullable instancetype)initWithRegistryID:(uint64_t)registryID {
    self = [super init];
    if (!self) return nil;
    _condition = [[NSCondition alloc] init];
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID));
    if (!service) return nil;
    _interface = [[IOUSBHostInterface alloc] initWithIOService:service options:IOUSBHostObjectInitOptionsNone queue:nil error:nil interestHandler:nil];
    IOObjectRelease(service);
    if (!_interface) return nil;
    const IOUSBConfigurationDescriptor *configuration = _interface.configurationDescriptor;
    const IOUSBInterfaceDescriptor *descriptor = _interface.interfaceDescriptor;
    if (configuration && descriptor) {
        const IOUSBEndpointDescriptor *endpoint = NULL;
        while ((endpoint = IOUSBGetNextEndpointDescriptor(configuration, descriptor, (const IOUSBDescriptorHeader *)endpoint))) {
            if ((endpoint->bmAttributes & 3) != 2) continue;
            IOUSBHostPipe *pipe = [_interface copyPipeWithAddress:endpoint->bEndpointAddress error:nil];
            if (endpoint->bEndpointAddress & 0x80) _input = pipe;
            else _output = pipe;
        }
    }
    if (!_input || !_output) { [self close]; return nil; }
    return self;
}

- (nullable NSData *)readPacket {
    [_condition lock];
    if (_closed || !_input) { [_condition unlock]; return nil; }
    IOUSBHostPipe *pipe = _input;
    _activeIO++;
    [_condition unlock];

    NSMutableData *data = [NSMutableData dataWithLength:packetSize];
    NSUInteger length = 0;
    BOOL ok = NO;
    // Use a finite timeout so close can never stall waiting for an unsubmitted I/O request.
    for (;;) {
        [_condition lock];
        BOOL closed = _closed;
        [_condition unlock];
        if (closed) break;
        NSError *error = nil;
        ok = [pipe sendIORequestWithData:data bytesTransferred:&length completionTimeout:1.0 error:&error];
        if (ok || error.code != kIOReturnTimeout) break;
    }

    [_condition lock];
    _activeIO--;
    if (_closed && _activeIO == 0) [_condition broadcast];
    [_condition unlock];
    return (ok && length == packetSize) ? data : nil;
}

- (BOOL)writePacket:(NSData *)packet {
    if (packet.length != packetSize) return NO;
    [_condition lock];
    if (_closed || !_output) { [_condition unlock]; return NO; }
    IOUSBHostPipe *pipe = _output;
    _activeIO++;
    [_condition unlock];

    NSUInteger length = 0;
    BOOL ok = [pipe sendIORequestWithData:[packet mutableCopy] bytesTransferred:&length completionTimeout:5 error:nil] && length == packetSize;

    [_condition lock];
    _activeIO--;
    if (_closed && _activeIO == 0) [_condition broadcast];
    [_condition unlock];
    return ok;
}

- (void)close {
    [_condition lock];
    if (_closed) {
        while (!_destroyed) [_condition wait];
        [_condition unlock];
        return;
    }
    _closed = YES;
    IOUSBHostPipe *input = _input, *output = _output;
    IOUSBHostInterface *interface = _interface;
    while (_activeIO > 0) {
        [_condition unlock];
        [input abortWithOption:IOUSBHostAbortOptionSynchronous error:nil];
        [output abortWithOption:IOUSBHostAbortOptionSynchronous error:nil];
        [_condition lock];
        if (_activeIO > 0) [_condition waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    _input = nil;
    _output = nil;
    _interface = nil;
    [_condition unlock];
    @try {
        [interface destroy];
    } @finally {
        [_condition lock];
        _destroyed = YES;
        [_condition broadcast];
        [_condition unlock];
    }
}

- (void)dealloc { [self close]; }
@end
