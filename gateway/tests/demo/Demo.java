package com.github.catvod.spider;

import android.content.Context;
import android.text.TextUtils;
import android.util.Base64;
import com.github.catvod.bean.Class;
import com.github.catvod.bean.Result;
import com.github.catvod.bean.Vod;
import com.github.catvod.crawler.Spider;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;

public class Demo extends Spider {
    private String ext = "";

    @Override
    public void init(Context context, String extend) {
        ext = extend;
        context.getSharedPreferences("demo", 0).edit()
                .putString("ext", extend).apply();
    }

    @Override
    public String homeContent(boolean filter) {
        List<Class> classes = Arrays.asList(
                new Class("1", "电影"), new Class("2", "剧集"));
        List<Vod> list = Arrays.asList(
                new Vod("m1", "演示电影" + (TextUtils.isEmpty(ext) ? "" : ext),
                        "https://example.com/p.jpg", "HD"));
        return Result.string(classes, list);
    }

    @Override
    public String categoryContent(String tid, String pg, boolean filter,
                                  HashMap<String, String> extend) {
        return Result.string(Integer.parseInt(pg), 1, 20, 1,
                Arrays.asList(new Vod("m1", "分类" + tid, "", "")));
    }

    @Override
    public String detailContent(List<String> ids) {
        Vod vod = new Vod(ids.get(0), "演示详情", "", "");
        vod.setVodPlayFrom("演示线路");
        vod.setVodPlayUrl("第1集$https://example.com/v.m3u8");
        vod.setVodContent(Base64.encodeToString("网关".getBytes(), 0));
        return Result.string(vod);
    }

    @Override
    public String searchContent(String key, boolean quick) {
        return Result.string(Arrays.asList(
                new Vod("m1", "搜到:" + key, "", "")));
    }

    @Override
    public String playerContent(String flag, String id,
                                List<String> vipFlags) {
        return Result.string(id);
    }
}
