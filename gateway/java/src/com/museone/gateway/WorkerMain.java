package com.museone.gateway;

import android.content.Context;
import com.google.gson.Gson;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * JAR spider worker：JSON Lines 协议，一个 JVM 服务同一 JAR 的全部站点。
 * 每行请求带 id 与站点身份 {className, ext, siteKey, sandbox}，
 * 回复 {id, ok, result|error}；不同站并行执行（线程池），
 * 同一站实例串行（spider 一般非线程安全）。
 * 旧协议（先 init 一行、之后只带 action）仍兼容。
 * 转换后的 spider jar 已在 classpath 里（父加载器优先，
 * 宿主垫片覆盖 JAR 自带的 catvod 类）。
 */
public class WorkerMain {
    private static final Gson GSON = new Gson();
    private final Map<String, Object> spiders = new ConcurrentHashMap<>();
    private volatile Object legacySpider;
    private static volatile boolean hostInitialized;

    public static void main(String[] args) throws Exception {
        // Android 的 PKCS7Padding 在标准 JVM 上不存在，插件用到就整站报错，
        // 必须先把兼容 Provider 装上。
        com.museone.gateway.crypto.AndroidCryptoProvider.install();
        WorkerMain worker = new WorkerMain();
        ExecutorService pool = Executors.newFixedThreadPool(8, r -> {
            Thread t = new Thread(r, "jar-spider");
            t.setDaemon(true);
            return t;
        });
        BufferedReader reader = new BufferedReader(
                new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String line;
        while ((line = reader.readLine()) != null) {
            if (line.isBlank()) continue;
            JsonObject payload = JsonParser.parseString(line).getAsJsonObject();
            pool.submit(() -> worker.handle(payload));
        }
    }

    private void handle(JsonObject payload) {
        JsonObject reply = new JsonObject();
        if (payload.has("id")) reply.add("id", payload.get("id"));
        try {
            Object spider = null;
            if (payload.has("className")
                    && !payload.get("className").isJsonNull()) {
                spider = spiderFor(payload);
                legacySpider = spider;
            } else {
                spider = legacySpider;
            }
            if (payload.has("action")
                    && !payload.get("action").isJsonNull()) {
                if (spider == null) {
                    throw new IllegalStateException("spider 未初始化");
                }
                String result;
                synchronized (spider) {
                    result = call(spider, payload);
                }
                reply.addProperty("ok", true);
                reply.addProperty("result", result == null ? "{}" : result);
            } else {
                reply.addProperty("ok", true);
            }
        } catch (Throwable e) {
            Throwable cause = e instanceof InvocationTargetException
                    && e.getCause() != null ? e.getCause() : e;
            // 完整堆栈进日志：只打一行时 ExceptionInInitializerError
            // 的真正 cause（缺垫片/原生库加载失败）全被吞了，
            // 线上根本查不出根源。
            cause.printStackTrace(System.err);
            reply.addProperty("ok", false);
            reply.addProperty("error", "JAR 源出错: " + describe(cause));
        }
        synchronized (System.out) {
            System.out.println(GSON.toJson(reply));
            System.out.flush();
        }
    }

    private Object spiderFor(JsonObject payload) throws Exception {
        String className = payload.get("className").getAsString();
        String ext = payload.has("ext") && !payload.get("ext").isJsonNull()
                ? payload.get("ext").getAsString() : "";
        String siteKey = payload.has("siteKey")
                && !payload.get("siteKey").isJsonNull()
                ? payload.get("siteKey").getAsString() : "";
        String identity = className + "|" + siteKey + "|" + ext;
        Object existing = spiders.get(identity);
        if (existing != null) return existing;
        synchronized (spiders) {
            existing = spiders.get(identity);
            if (existing != null) return existing;
            if (spiders.size() > 128) spiders.clear();
            Object created = init(payload);
            spiders.put(identity, created);
            return created;
        }
    }

    private static String describe(Throwable e) {
        // ExceptionInInitializerError 本身没消息，真正原因在
        // cause 里（缺垫片类、原生库加载失败、context 为空）。
        // 只报外层名用户和我们都看不懂，必须透传 cause 链。
        StringBuilder out = new StringBuilder();
        for (Throwable cur = e; cur != null; cur = cur.getCause()) {
            if (out.length() > 0) out.append(" ← ");
            String msg = cur.getMessage();
            String name = cur.getClass().getSimpleName();
            out.append(msg == null || msg.isEmpty()
                    ? name : name + ": " + msg);
            if (cur instanceof NoClassDefFoundError
                    || cur instanceof NoSuchMethodError
                    || cur instanceof NoSuchFieldError) {
                out.append("（网关宿主垫片缺这个类/方法）");
            }
            if (cur instanceof UnsatisfiedLinkError) {
                out.append("（原生加固包，网关跑不了，换非加固仓）");
            }
            if (cur.getCause() == cur) break;
        }
        return out.toString();
    }

    private Object init(JsonObject payload) throws Exception {
        String className = payload.get("className").getAsString();
        String ext = payload.has("ext") && !payload.get("ext").isJsonNull()
                ? payload.get("ext").getAsString() : "";
        String siteKey = payload.has("siteKey")
                ? payload.get("siteKey").getAsString() : "";
        File sandbox = new File(payload.has("sandbox")
                ? payload.get("sandbox").getAsString()
                : System.getProperty("user.dir"));
        // 用 Application 当宿主 context：CatVod 系插件普遍会把
        // Init.context 强转成 android.app.Application，给裸 Context 会抛
        // ClassCastException，整站初始化失败。
        Context context = new android.app.Application(sandbox);

        // JAR 的 Init.init(Context)：普通 JAR 做初始化，
        // 加固 JAR 靠它解密；一个 JVM 只做一次，失败不阻断。
        if (!hostInitialized) {
            synchronized (WorkerMain.class) {
                if (!hostInitialized) {
                    hostInitialized = true;
                    try {
                        Class<?> initClass = Class.forName(
                                "com.github.catvod.spider.Init");
                        Method init = initClass.getMethod(
                                "init", Context.class);
                        init.invoke(null, context);
                    } catch (Throwable initError) {
                        // 没有 Init 是正常的；有 Init 却失败要留痕，
                        // 否则后面 Guard 源报 ExceptionInInitializerError
                        // 时查不到是 Init 这步先死的。
                        System.err.println("[jar-worker] Init.init 失败: "
                                + describe(initError));
                    }
                }
            }
        }

        Class<?> cls = Class.forName("com.github.catvod.spider." + className);
        Object spider = cls.getDeclaredConstructor().newInstance();
        try {
            Field field = findField(cls, "siteKey");
            if (field != null) {
                field.setAccessible(true);
                field.set(spider, siteKey);
            }
        } catch (Throwable ignored) {
        }
        try {
            Method init = findMethod(cls, "init", Context.class, String.class);
            if (init != null) {
                init.invoke(spider, context, ext);
            } else {
                Method initOnly = findMethod(cls, "init", Context.class);
                if (initOnly != null) initOnly.invoke(spider, context);
            }
        } catch (InvocationTargetException e) {
            if (e.getCause() instanceof Exception) throw (Exception) e.getCause();
            throw e;
        }
        return spider;
    }

    private String call(Object spider, JsonObject payload) throws Exception {
        String action = payload.get("action").getAsString();
        JsonObject args = payload.has("arguments")
                && payload.get("arguments").isJsonObject()
                ? payload.getAsJsonObject("arguments") : new JsonObject();
        Class<?> cls = spider.getClass();
        switch (action) {
            case "home": {
                boolean filter = !args.has("filter")
                        || args.get("filter").getAsBoolean();
                String result = invokeString(spider, cls, "homeContent",
                        new Class<?>[]{boolean.class}, filter);
                if (!hasList(result)) {
                    try {
                        String videos = invokeString(spider, cls, "homeVideoContent",
                                new Class<?>[]{});
                        if (hasList(videos)) result = merge(result, videos);
                    } catch (Throwable ignored) {
                    }
                }
                return result;
            }
            case "category": {
                HashMap<String, String> extend = new HashMap<>();
                if (args.has("extend") && args.get("extend").isJsonObject()) {
                    for (var entry : args.getAsJsonObject("extend").entrySet()) {
                        extend.put(entry.getKey(),
                                entry.getValue().isJsonPrimitive()
                                        ? entry.getValue().getAsString()
                                        : entry.getValue().toString());
                    }
                }
                return invokeString(spider, cls, "categoryContent",
                        new Class<?>[]{String.class, String.class,
                                boolean.class, HashMap.class},
                        str(args, "tid"), str(args, "page", "1"),
                        !args.has("filter") || args.get("filter").getAsBoolean(),
                        extend);
            }
            case "search": {
                String keyword = str(args, "keyword");
                boolean quick = args.has("quick")
                        && args.get("quick").getAsBoolean();
                Method three = findMethod(cls, "searchContent",
                        String.class, boolean.class, String.class);
                if (three != null) {
                    return (String) three.invoke(spider, keyword, quick,
                            str(args, "page", "1"));
                }
                return invokeString(spider, cls, "searchContent",
                        new Class<?>[]{String.class, boolean.class},
                        keyword, quick);
            }
            case "detail":
                return invokeString(spider, cls, "detailContent",
                        new Class<?>[]{List.class}, strList(args, "ids"));
            case "play":
                return invokeString(spider, cls, "playerContent",
                        new Class<?>[]{String.class, String.class, List.class},
                        str(args, "flag"), str(args, "id"),
                        strList(args, "vipFlags"));
            default:
                throw new IllegalArgumentException("未知 action: " + action);
        }
    }

    private String invokeString(Object spider, Class<?> cls, String name,
                                Class<?>[] types, Object... values)
            throws Exception {
        Method method = findMethod(cls, name, types);
        if (method == null) {
            throw new NoSuchMethodException(name);
        }
        try {
            Object result = method.invoke(spider, values);
            return result == null ? "{}" : result.toString();
        } catch (InvocationTargetException e) {
            if (e.getCause() instanceof Exception) throw (Exception) e.getCause();
            throw e;
        }
    }

    private static Method findMethod(Class<?> cls, String name,
                                     Class<?>... types) {
        for (Class<?> c = cls; c != null; c = c.getSuperclass()) {
            try {
                Method m = c.getDeclaredMethod(name, types);
                m.setAccessible(true);
                return m;
            } catch (NoSuchMethodException ignored) {
            }
        }
        try {
            return cls.getMethod(name, types);
        } catch (NoSuchMethodException e) {
            return null;
        }
    }

    private static Field findField(Class<?> cls, String name) {
        for (Class<?> c = cls; c != null; c = c.getSuperclass()) {
            try {
                return c.getDeclaredField(name);
            } catch (NoSuchFieldException ignored) {
            }
        }
        return null;
    }

    private static String str(JsonObject args, String key) {
        return str(args, key, "");
    }

    private static String str(JsonObject args, String key, String fallback) {
        if (!args.has(key) || args.get(key).isJsonNull()) return fallback;
        JsonElement el = args.get(key);
        return el.isJsonPrimitive() ? el.getAsString() : el.toString();
    }

    private static List<String> strList(JsonObject args, String key) {
        List<String> out = new ArrayList<>();
        if (args.has(key) && args.get(key).isJsonArray()) {
            for (JsonElement el : args.getAsJsonArray(key)) {
                out.add(el.isJsonPrimitive() ? el.getAsString() : el.toString());
            }
        }
        return out;
    }

    private static boolean hasList(String json) {
        try {
            JsonObject obj = JsonParser.parseString(json).getAsJsonObject();
            return obj.has("list") && obj.get("list").isJsonArray()
                    && !obj.getAsJsonArray("list").isEmpty();
        } catch (Exception e) {
            return false;
        }
    }

    private static String merge(String base, String extra) {
        try {
            JsonObject a = JsonParser.parseString(
                    base == null || base.isBlank() ? "{}" : base)
                    .getAsJsonObject();
            JsonObject b = JsonParser.parseString(extra).getAsJsonObject();
            for (var entry : b.entrySet()) {
                if (!a.has(entry.getKey())) a.add(entry.getKey(), entry.getValue());
            }
            return GSON.toJson(a);
        } catch (Exception e) {
            return extra;
        }
    }
}
