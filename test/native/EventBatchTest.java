package ly.count.android.sdk;

import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/** JVM contract test. Run with assertions enabled (see scripts/test_event_batch.sh). */
public final class EventBatchTest {
    private static JSONObject event(String name, Map<String, Object> segmentation) {
        return new JSONObject().put("key", name).put("count", 1).put("id", "countly-id")
            .put("segmentation", new JSONObject(EventBatch.stamp(segmentation)));
    }

    private static List<String> chunks(JSONArray events) throws Exception {
        return EventBatch.requestChunks(URLEncoder.encode(events.toString(), "UTF-8"));
    }

    private static JSONObject body(String chunk) {
        String json = EventBatch.jsonBodyForQuery("app_key=local&timestamp=1" + chunk + "&callback_id=123");
        assert json != null && json.getBytes(StandardCharsets.UTF_8).length <= 50 * 1024;
        JSONObject body = new JSONObject(json);
        long sentAt = body.getLong("sentAt");
        long now = System.currentTimeMillis();
        assert sentAt > 1_000_000_000_000L && Math.abs(now - sentAt) < 5_000L : sentAt;
        body.remove("sentAt");
        body.getJSONObject("context").remove("app");
        return body;
    }

    public static void main(String[] args) throws Exception {
        JSONObject fixture = new JSONObject(Files.readString(Path.of(args[0])));
        EventBatch.setEventFields(java.util.List.of("eventId", "occurredAt", "sessionId", "seq", "userId", "pageName"));
        EventBatch.setContextOverrides(fixture.getJSONObject("common").toMap());
        JSONObject follow = event("user_follow", fixture.getJSONObject("segmentation").toMap());
        JSONObject page = event("page_view", Map.of("pageName", "preferences", "userId", ""));
        EventBatch.setContextOverrides(Map.of("userId", "other-user", "locale", "en", "screenWidth", ""));
        JSONObject next = event("page_view", Map.of());
        List<String> batches = chunks(new JSONArray().put(follow).put(page).put(next).put(follow));
        assert batches.size() == 3;
        assert !batches.get(0).contains("_batch_sent_at");

        EventBatch.reset(); // cold retry before Dart init
        JSONObject first = body(batches.get(0));
        assert first.similar(fixture.getJSONObject("expected")) : first;
        JSONObject second = body(batches.get(1));
        assert second.getJSONObject("context").getString("locale").equals("en");
        assert second.getJSONObject("context").getString("screenWidth").isEmpty();
        assert second.getJSONObject("context").getString("userId").equals("other-user");
        assert !second.getJSONObject("context").has("deviceId");
        assert second.getJSONObject("context").length() == 3;
        assert first.getJSONArray("events").getJSONObject(1).getString("userId").isEmpty();
        assert !second.getJSONArray("events").getJSONObject(0).has("userId");
        EventBatch.setContextOverrides(Map.of("sentAt", 1, "deviceId", "changed"));
        assert body(batches.get(0)).similar(first);

        List<String> many = chunks(new JSONArray(Collections.nCopies(51, page)));
        assert many.size() == 2 && body(many.get(0)).getJSONArray("events").length() == 50;
        assert body(many.get(1)).getJSONArray("events").length() == 1;
        JSONObject large = event("large", Map.of("label", "雪".repeat(9000)));
        List<String> split = chunks(new JSONArray().put(large).put(large));
        assert split.size() == 2;
        for (String chunk : split) assert body(chunk).getJSONArray("events").length() == 1;

        JSONObject broken = event("broken", Map.of());
        broken.getJSONObject("segmentation").put("_batch_context", "{");
        List<String> recovered = chunks(new JSONArray().put(follow).put(broken).put(page));
        assert recovered.size() == 1 && body(recovered.get(0)).similar(first);
        assert EventBatch.jsonBodyForQuery(batches.get(0) + "&_batch_context=%7B") == null;
        JSONObject oversized = event("oversized", Map.of("label", "雪".repeat(18000)));
        List<String> kept = chunks(new JSONArray().put(oversized).put(page));
        assert kept.size() == 1 && body(kept.get(0)).getJSONArray("events").length() == 1;

        assert chunks(new JSONArray().put(event("[CLY]_view", Map.of()))).isEmpty();
        assert EventBatch.jsonBodyForQuery("begin_session=1") == null;
        assert EventBatch.jsonBodyForQuery("events=%5Bnull%5D") == null;
        assert !EventBatch.isSuccessResponse("{\"result\":\"Success\"}");
        assert !EventBatch.isSuccessResponse("{\"code\":\"error\",\"result\":true}");
        assert EventBatch.isSuccessResponse("{\"code\":\"ok\",\"data\":{\"pauseSeconds\":null}}");
        assert !EventBatch.isPaused();
        assert EventBatch.isSuccessResponse("{\"code\":\"ok\",\"data\":{\"pauseSeconds\":30}}");
        assert EventBatch.isPaused();
    }
}
