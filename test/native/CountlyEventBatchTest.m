#import "CountlyEventBatch.h"
#include <assert.h>

static NSDictionary *event(NSString *name, NSDictionary *segmentation)
{
    return @{@"key": name, @"count": @1, @"id": @"countly-id",
             @"segmentation": [CountlyEventBatch stampSegmentation:segmentation]};
}

static NSArray *chunks(NSArray *events)
{
    NSData *data = [NSJSONSerialization dataWithJSONObject:events options:0 error:NULL];
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *encoded = [json stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    return [CountlyEventBatch requestChunksFromEventsJSON:encoded];
}

static NSDictionary *body(NSString *chunk)
{
    NSString *query = [NSString stringWithFormat:@"app_key=local&timestamp=1%@&callback_id=123", chunk];
    NSData *data = [CountlyEventBatch jsonBodyForQuery:query];
    assert(data.length && data.length <= 50 * 1024);
    NSMutableDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL];
    NSNumber *sentAt = json[@"sentAt"];
    long long now = (long long)(NSDate.date.timeIntervalSince1970 * 1000.0);
    long long sent = sentAt.longLongValue;
    assert([sentAt isKindOfClass:NSNumber.class] && sent > 1000000000000LL && llabs(now - sent) < 5000);
    [json removeObjectForKey:@"sentAt"];
    [json[@"context"] removeObjectForKey:@"app"];
    return json;
}

static BOOL accepted(NSString *response)
{
    return [CountlyEventBatch isSuccessResponse:[response dataUsingEncoding:NSUTF8StringEncoding]];
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        assert(argc == 2);
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        NSDictionary *fixture = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        [CountlyEventBatch setEventFields:@[@"eventId", @"occurredAt", @"sessionId", @"seq", @"userId", @"pageName"]];
        [CountlyEventBatch setContextOverrides:fixture[@"common"]];
        NSDictionary *follow = event(@"user_follow", fixture[@"segmentation"]);
        NSDictionary *page = event(@"page_view", @{@"pageName": @"preferences", @"userId": @""});
        [CountlyEventBatch setContextOverrides:@{@"userId": @"other-user", @"locale": @"en", @"screenWidth": @""}];
        NSDictionary *next = event(@"page_view", @{});
        NSArray *batches = chunks(@[follow, page, next, follow]);
        assert(batches.count == 3);
        assert(![batches[0] containsString:@"_batch_sent_at"]);

        [CountlyEventBatch reset]; // cold retry before Dart init
        NSMutableDictionary *first = body(batches[0]).mutableCopy;
        assert([first isEqualToDictionary:fixture[@"expected"]]);
        NSDictionary *second = body(batches[1]);
        assert([second[@"context"][@"locale"] isEqual:@"en"]);
        assert([second[@"context"][@"screenWidth"] isEqual:@""]);
        assert([second[@"context"][@"userId"] isEqual:@"other-user"]);
        assert(second[@"context"][@"deviceId"] == nil);
        assert([second[@"context"] count] == 3);
        assert([first[@"events"][1][@"userId"] isEqual:@""]);
        assert(second[@"events"][0][@"userId"] == nil);
        [CountlyEventBatch setContextOverrides:@{@"sentAt": @1, @"deviceId": @"changed"}];
        assert([body(batches[0]) isEqualToDictionary:first]);

        NSMutableArray *events = [NSMutableArray new];
        for (int i = 0; i < 51; i++) [events addObject:page];
        NSArray *many = chunks(events);
        assert(many.count == 2 && [body(many[0])[@"events"] count] == 50);
        assert([body(many[1])[@"events"] count] == 1);
        NSString *label = [@"" stringByPaddingToLength:9000 withString:@"雪" startingAtIndex:0];
        NSDictionary *large = event(@"large", @{@"label": label});
        NSArray *split = chunks(@[large, large]);
        assert(split.count == 2);
        for (NSString *chunk in split) assert([body(chunk)[@"events"] count] == 1);

        NSDictionary *broken = @{@"key": @"broken", @"segmentation": @{@"_batch_context": @"{"}};
        NSArray *recovered = chunks(@[follow, broken, page]);
        assert(recovered.count == 1 && [body(recovered[0]) isEqualToDictionary:first]);
        assert(![CountlyEventBatch jsonBodyForQuery:[batches[0] stringByAppendingString:@"&_batch_context=%7B"]]);
        NSString *oversized = [@"" stringByPaddingToLength:18000 withString:@"雪" startingAtIndex:0];
        NSArray *kept = chunks(@[event(@"oversized", @{@"label": oversized}), page]);
        assert(kept.count == 1 && [body(kept[0])[@"events"] count] == 1);

        assert(!chunks(@[event(@"[CLY]_view", @{})]).count);
        assert(![CountlyEventBatch jsonBodyForQuery:@"begin_session=1"]);
        assert(![CountlyEventBatch jsonBodyForQuery:@"events=%5Bnull%5D"]);
        assert(!accepted(@"{\"result\":\"Success\"}"));
        assert(!accepted(@"{\"code\":\"error\",\"result\":true}"));
        assert(accepted(@"{\"code\":\"ok\",\"data\":{\"pauseSeconds\":null}}"));
        assert(![CountlyEventBatch isPaused]);
        assert(accepted(@"{\"code\":\"ok\",\"data\":{\"pauseSeconds\":30}}"));
        assert([CountlyEventBatch isPaused]);
    }
    return 0;
}
