#import <Foundation/Foundation.h>

static inline int WQHexDigit(unichar c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static inline NSData *WQBytesFromHexText(NSString *text)
{
    if (text.length % 2) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:text.length / 2];
    uint8_t *bytes = data.mutableBytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        int high = WQHexDigit([text characterAtIndex:i * 2]);
        int low = WQHexDigit([text characterAtIndex:i * 2 + 1]);
        if (high < 0 || low < 0) return nil;
        bytes[i] = (uint8_t)((high << 4) | low);
    }
    return data;
}

static inline NSString *WQHexTextForBytes(NSData *data)
{
    static const char digits[] = "0123456789abcdef";
    NSMutableData *hex = [NSMutableData dataWithLength:data.length * 2];
    char *output = hex.mutableBytes;
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        output[2 * i] = digits[bytes[i] >> 4];
        output[2 * i + 1] = digits[bytes[i] & 15];
    }
    return [[NSString alloc] initWithData:hex encoding:NSASCIIStringEncoding];
}
