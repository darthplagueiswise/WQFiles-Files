#import "WQBase64Document.h"
#import "WQMessagePack.h"
#import "WQBytes.h"
#import "WQProtobuf.h"
#import "WQEmbeddedPlist.h"
#import "WQPlistEditorSupport.h"

@interface WQB64Record : NSObject <WQEditableField>
@property(nonatomic,copy) NSString *title,*kind,*text,*initial,*original,*separator;
@property(nonatomic,strong) NSData *bytes,*replacement;
@property(nonatomic,strong) id<WQFieldDocument> nested;
@property(nonatomic,copy) NSArray<NSDictionary *> *layers;
@property(nonatomic) BOOL isText,structured;
- (NSString *)encodedLine;
@end
@implementation WQB64Record
- (NSArray *)children { return self.protobufPayload.configurationFields ?: self.nested.fields; }
- (WQProtobuf *)protobufPayload {
    return [self.nested isKindOfClass:WQProtobuf.class] ? (WQProtobuf *)self.nested : nil;
}
- (BOOL)setEditedText:(NSString *)text {
    if(self.nested || text.length > WQPMaxDecodedPayloadBytes*2)return NO;
    if([text isEqual:self.initial]){self.replacement=nil;self.text=self.initial;return YES;}
    NSData *data=nil;
    if(self.isText)data=[text dataUsingEncoding:NSUTF8StringEncoding];
    else data = WQBytesFromHexText(text);
    if(!data.length || data.length>WQPMaxDecodedPayloadBytes)return NO;
    self.replacement=data;self.text=text;return YES;
}
- (NSString *)encodedLine {
    NSData *d=self.nested?self.nested.encodedData:self.replacement?:self.bytes;
    if(!d.length || d.length>WQPMaxDecodedPayloadBytes)return nil;
    if([d isEqual:self.bytes])return self.original;
    NSString *encoded = nil;
    for (NSDictionary *layer in self.layers.reverseObjectEnumerator) {
        encoded = WQPEncodeBase64Layer(d, layer);
        d = [encoded dataUsingEncoding:NSUTF8StringEncoding];
        if (d.length > 4 * 1024 * 1024) return nil;
    }
    return encoded;
}
@end

static id<WQFieldDocument> decodeBinary(NSData *bytes, NSString **kind, BOOL allowProtobuf)
{
    static _Thread_local NSUInteger depth;
    if (!bytes.length || bytes.length > WQPMaxDecodedPayloadBytes || depth >= 8) return nil;
    depth++;
    id<WQFieldDocument> document = [WQEmbeddedPlist documentWithData:bytes];
    NSString *type = @"Binary plist";
    if (!document) {
        const uint8_t *raw = bytes.bytes;
        uint8_t lead = raw[0];
        BOOL container = (lead >= 0x80 && lead <= 0x9f) || (lead >= 0xdc && lead <= 0xdf);
        WQMessagePack *mp = container ? [WQMessagePack documentWithData:bytes] : nil;
        if (mp.singleContainer) { document = mp; type = @"MessagePack"; }
        else if (allowProtobuf) {
            WQProtobuf *pb = [WQProtobuf documentWithData:bytes];
            if ([pb hasWireEvidenceForNamedFile:NO] &&
                [pb.encodedData isEqual:bytes]) {
                document = pb;
                type = @"Protobuf";
            }
        }
    }
    depth--;
    if (document && kind) *kind = type;
    return document;
}

id<WQFieldDocument> WQDecodeEmbeddedContainer(NSData *bytes, NSString **kind)
{
    return decodeBinary(bytes, kind, NO);
}

id<WQFieldDocument> WQDecodeBinaryPayload(NSData *bytes, NSString **kind)
{
    return decodeBinary(bytes, kind, YES);
}

static WQB64Record *decodeRecord(NSString *source)
{
    NSMutableArray *layers = [NSMutableArray array];
    NSData *bytes = nil;
    NSString *text = source;
    id<WQFieldDocument> binary = nil;
    NSString *binaryKind = nil;
    while (text && layers.count < 8) {
        BOOL url = NO, unpadded = NO;
        NSData *decoded = WQPDecodeBase64(text, &url, &unpadded);
        if (!decoded) break;
        // A readable first layer is evidence. Deeper speculative decoding of
        // plain words may produce arbitrary bytes. Require a recognized
        // format or explicit Base64 punctuation for opaque inner layers.
        NSString *inner = WQPReadableUTF8(decoded);
        BOOL json = inner && WQPIsJSONPayload(decoded);
        if (!json && (!inner || [inner characterAtIndex:0] < 32))
            binary = WQDecodeBinaryPayload(decoded, &binaryKind);
        if (layers.count && !inner && !binary &&
            ![text hasSuffix:@"="] && ![text containsString:@"+"] && ![text containsString:@"/"]) break;
        [layers addObject:@{@"original":text, @"url":@(url), @"unpadded":@(unpadded)}];
        bytes = decoded;
        text = inner;
        if (json || binary) break;
    }
    if (!bytes) return nil;
    WQB64Record *r = [WQB64Record new];
    r.original = source; r.bytes = bytes; r.layers = layers;
    if (binary) {
        r.nested = binary;
        r.kind = [@"Base64 " stringByAppendingString:binaryKind];
        r.structured = YES;
    } else if (text && WQPIsJSONPayload(bytes)) {
        r.nested = [WQJSONDocument documentWithData:bytes];
        r.kind = @"Base64 JSON";
        NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        r.structured = r.nested && ([trimmed hasPrefix:@"{"] || [trimmed hasPrefix:@"["]);
    }
    if (!r.nested) {
        r.isText = text != nil;
        r.kind = text ? @"Base64 UTF-8" : @"Base64 binary (hex)";
        if (text) r.text = text;
        else r.text = WQHexTextForBytes(bytes);
    }
    r.initial = r.text;
    return r;
}
@implementation WQBase64Document
+ (instancetype)binaryDocumentWithString:(NSString *)value {
    if (value.length < 2 || value.length > 4*1024*1024) return nil;
    BOOL marked = [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"=+/"]].location != NSNotFound;
    // A lone underscore or hyphen in an identifier is not a binary marker.
    BOOL urlSafe = [value containsString:@"-"] || [value containsString:@"_"];
    if (!marked && !urlSafe && value.length < 4) return nil;
    if (urlSafe && ([value hasPrefix:@"-"] || [value hasPrefix:@"_"] ||
                    ([value containsString:@"-"] && [value containsString:@"_"]))) marked = YES;
    NSData *bytes = WQPDecodeBase64(value, NULL, NULL);
    if (!bytes.length) return nil;
    WQBase64Document *doc = [self documentWithData:[value dataUsingEncoding:NSUTF8StringEncoding]];
    if (doc.structuredPayload && ![doc.payloadKind isEqual:@"Base64 JSON"]) return doc;
    WQB64Record *first = doc.fields.firstObject;
    if (first.layers.count > 1 && !first.isText && !first.nested) return doc;
    return marked && !WQPReadableUTF8(bytes) ? doc : nil;
}
- (NSString *)payloadKind {
    return self.multipleRecords ? @"Base64" : [(WQB64Record *)self.fields.firstObject kind];
}
- (NSArray *)embeddedFields {
    WQB64Record *record = self.fields.firstObject;
    return self.multipleRecords ? self.fields : record.children ?: self.fields;
}
+ (instancetype)documentWithData:(NSData *)data {
    if (!data.length || data.length > 4*1024*1024) return nil;
    NSString *source = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!source.length) return nil;
    NSMutableArray *records = [NSMutableArray array];
    // Wrapped structured content is one record, even when a backup inserts
    // tabs or CRLF at positions that happen to be valid Base64 boundaries.
    WQB64Record *whole = decodeRecord(source);
    if (whole && (whole.structured || [source rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound)) {
        whole.title = @"Record 1"; whole.separator = @"";
        [records addObject:whole];
    } else {
        NSUInteger p = 0;
        while (p < source.length) {
            NSUInteger start = p;
            while (p < source.length && [source characterAtIndex:p]!='\n' && [source characterAtIndex:p]!='\r') p++;
            WQB64Record *record = decodeRecord([source substringWithRange:NSMakeRange(start,p-start)]);
            if (!record || records.count >= 65536) return nil;
            NSUInteger sep = p;
            if (p < source.length && [source characterAtIndex:p]=='\r') p++;
            if (p < source.length && [source characterAtIndex:p]=='\n') p++;
            record.separator = [source substringWithRange:NSMakeRange(sep,p-sep)];
            record.title = [NSString stringWithFormat:@"Record %lu", (unsigned long)records.count+1];
            [records addObject:record];
        }
    }
    WQBase64Document *doc = [self new];
    doc->_fields = records;
    doc->_multipleRecords = records.count > 1;
    for (WQB64Record *r in records) if (r.structured) { doc->_structuredPayload = YES; break; }
    return doc;
}
- (NSData *)encodedData {
    NSMutableString *out=[NSMutableString string];
    for(WQB64Record *r in self.fields){NSString *s=[r encodedLine];if(!s)return nil;[out appendString:s];[out appendString:r.separator];if(out.length>4*1024*1024)return nil;}
    return [out dataUsingEncoding:NSUTF8StringEncoding];
}
@end
