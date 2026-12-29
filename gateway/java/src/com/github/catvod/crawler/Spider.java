package com.github.catvod.crawler;

import android.content.Context; import java.util.*;
public class Spider {
  public String siteKey = "";
  protected Context context;
  public void init(Context context) throws Exception { this.context = context; }
  public void init(Context context, String extend) throws Exception { this.context = context; }
  public String homeContent(boolean filter) throws Exception { return ""; }
  public String homeVideoContent() throws Exception { return ""; }
  public String categoryContent(String tid, String pg, boolean filter,
      HashMap<String,String> extend) throws Exception { return ""; }
  public String detailContent(List<String> ids) throws Exception { return ""; }
  public String searchContent(String key, boolean quick) throws Exception { return ""; }
  public String searchContent(String key, boolean quick, String pg) throws Exception {
    return searchContent(key, quick); }
  public String playerContent(String flag, String id,
      List<String> vipFlags) throws Exception { return ""; }
  public Object[] proxyLocal(Map<String,String> params) throws Exception { return null; }
  public void destroy() {}
  public String getSiteKey(){ return siteKey; }
  public static okhttp3.Dns safeDns(){ return okhttp3.Dns.SYSTEM; }
  public static okhttp3.OkHttpClient client(){ return com.github.catvod.net.OkHttp.get().client(); }
}
