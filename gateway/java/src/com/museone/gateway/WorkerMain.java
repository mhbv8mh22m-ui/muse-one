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

/**
 * JAR spider worker：JSON Lines 协议，常驻一个站点实例。
 * 第一行 init {className, ext, siteKey, sandbox}，
 * 之后每行 {action, arguments}，回 {ok, result|error}。
 * 转换后的 spider jar 已在 classpath 里（父加载器优先，
 * 宿主垫片覆盖 JAR 自带的 catvod 类）。
 */
public class WorkerMain {
    private static final Gson GSON = new Gson();
    private Object spider;

    public static void main(String[] args) throws Exception {
        WorkerMain worker = new WorkerMain();
        BufferedReader reader = new BufferedReader(
                new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String line;
        while ((line = reader.readLine()) != null) {
            if (line.isBlank()) continue;
            JsonObject payload = JsonParser.parseString(line).getAsJsonObject();
            JsonObject reply = new JsonObject();
            try {
                if (worker.spider == null) {
                    worker.init(payload);
                    reply.addProperty("ok", true);
                } else {
                    String result = worker.call(payload);
                    reply.addProperty("ok", true);
                    reply.addProperty("result", result == null ? "{}" : result);
                }
            } catch (Throwable e) {
                Throwable cause = e instanceof InvocationTargetException
                        && e.getCause() != null ? e.getCause() : e;
                System.err.println("[jar-worker] " + cause);
                reply.addProperty("ok", false);
                reply.addProperty("error", "JAR 源出错: " + describe(cause));
            }
            System.out.println(GSON.toJson(reply));
            System.out.flush();
        }
    }

    private static String describe(Throwable e) {
        String msg = e.getMessage();
        String name = e.getClass().getSimpleName();
        if (e instanceof NoClassDefFoundError
                || e instanceof NoSuchMethodError
                || e instanceof NoSuchFieldError) {
            return name + " " + msg + "（网关宿主垫片缺这个类/方法）";
        }
        return msg == null || msg.isEmpty() ? name : name + ": " + msg;
    }

    private void init(JsonObject payload) throws Exception {
        String className = payload.get("className").getAsString();
        String ext = payload.has("ext") && !payload.get("ext").isJsonNull()
                ? payload.get("ext").getAsString() : "";
        String siteKey = payload.has("siteKey")
                ? payload.get("siteKey").getAsString() : "";
        File sandbox = new File(payload.has("sandbox")
                ? payload.get("sandbox").getAsString()
                : System.getProperty("user.dir"));
        Context context = new Context(sandbox);

        // JAR 的 Init.init(Context)：普通 JAR 做初始化，
        // 加固 JAR 靠它解密；失败不阻断，继续尝试实例化。
        try {
            Class<?> initClass = Class.forName("com.github.catvod.spider.Init");
            Method init = initClass.getMethod("init", Context.class);
            init.invoke(null, context);
        } catch (Throwable ignored) {
            // 没有 Init 或初始化失败时走普通路径
        }

        Class<?> cls = Class.forName("com.github.catvod.spider." + className);
        spider = cls.getDeclaredConstructor().newInstance();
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
    }

    private String call(JsonObject payload) throws Exception {
        String action = payload.get("action").getAsString();
        JsonObject args = payload.has("arguments")
                && payload.get("arguments").isJsonObject()
                ? payload.getAsJsonObject("arguments") : new JsonObject();
        Class<?> cls = spider.getClass();
        switch (action) {
            case "home": {
                boolean filter = !args.has("filter")
                        || args.get("filter").getAsBoolean();
                String result = invokeString(cls, "homeContent",
                        new Class<?>[]{boolean.class}, filter);
                if (!hasList(result)) {
                    try {
                        String videos = invokeString(cls, "homeVideoContent",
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
                return invokeString(cls, "categoryContent",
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
                return invokeString(cls, "searchContent",
                        new Class<?>[]{String.class, boolean.class},
                        keyword, quick);
            }
            case "detail":
                return invokeString(cls, "detailContent",
                        new Class<?>[]{List.class}, strList(args, "ids"));
            case "play":
                return invokeString(cls, "playerContent",
                        new Class<?>[]{String.class, String.class, List.class},
                        str(args, "flag"), str(args, "id"),
                        strList(args, "vipFlags"));
            default:
                throw new IllegalArgumentException("未知 action: " + action);
        }
    }

    private String invokeString(Class<?> cls, String name,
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
