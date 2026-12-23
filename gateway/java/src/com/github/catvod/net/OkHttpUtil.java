package com.github.catvod.net;

import okhttp3.*; import java.io.*; import java.net.*; import java.security.*;
import java.security.cert.X509Certificate; import java.util.*;
import java.util.concurrent.TimeUnit; import javax.net.ssl.*;
public class OkHttpUtil {
  private static final OkHttpUtil INSTANCE = new OkHttpUtil();
  private final OkHttpClient client;
  protected OkHttpUtil(){ client = build(); }
  public static OkHttpUtil get(){ return INSTANCE; }
  public OkHttpClient client(){ return client; }
  public void resetProxy(){}
  public void setProxy(String host,int port){}
  private static OkHttpClient build(){
    try{
      TrustManager[] tm={new X509TrustManager(){
        public void checkClientTrusted(X509Certificate[] c,String a){}
        public void checkServerTrusted(X509Certificate[] c,String a){}
        public X509Certificate[] getAcceptedIssuers(){return new X509Certificate[0];}}};
      SSLContext sc=SSLContext.getInstance("TLS"); sc.init(null,tm,new SecureRandom());
      CookieJar jar=new CookieJar(){
        private final Map<String,List<Cookie>> store=new HashMap<>();
        public void saveFromResponse(HttpUrl u,List<Cookie> cs){
          store.computeIfAbsent(u.host(),k->new ArrayList<>()).addAll(cs);}
        public List<Cookie> loadForRequest(HttpUrl u){
          return store.getOrDefault(u.host(),Collections.emptyList());}};
      return new OkHttpClient.Builder()
        .connectTimeout(15,TimeUnit.SECONDS).readTimeout(20,TimeUnit.SECONDS)
        .writeTimeout(15,TimeUnit.SECONDS).followRedirects(true)
        .followSslRedirects(true).cookieJar(jar)
        .sslSocketFactory(sc.getSocketFactory(),(X509TrustManager)tm[0])
        .hostnameVerifier((h,s)->true).build();
    }catch(Exception e){ return new OkHttpClient(); }
  }
  private static Request.Builder req(String url,Map<String,String> headers){
    Request.Builder b=new Request.Builder().url(url)
      .header("User-Agent","Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Safari/537.36");
    if(headers!=null) for(Map.Entry<String,String> e:headers.entrySet())
      if(e.getKey()!=null&&e.getValue()!=null) b.header(e.getKey(),e.getValue());
    return b;
  }
  private static OkResult exec(Request request){
    try(Response resp=INSTANCE.client.newCall(request).execute()){
      String body=resp.body()==null?"":resp.body().string();
      Map<String,String> hs=new HashMap<>();
      for(String n:resp.headers().names()) hs.put(n,resp.header(n));
      return new OkResult(resp.code(),body,hs);
    }catch(Exception e){ return new OkResult(0,"",new HashMap<>()); }
  }
  public static Response newCall(String url) throws IOException {
    return INSTANCE.client.newCall(req(url,null).build()).execute(); }
  public static Response newCall(String url,Map<String,String> headers) throws IOException {
    return INSTANCE.client.newCall(req(url,headers).build()).execute(); }
  public static String string(String url){ return string(url,null); }
  public static String string(String url,Map<String,String> headers){
    return exec(req(url,headers).build()).getBody(); }
  public static String string(String proxy,String url,Map<String,String> headers){
    return string(url,headers); }
  public static String string(String url,Map<String,String> params,Map<String,String> headers){
    HttpUrl.Builder b=HttpUrl.parse(url).newBuilder();
    if(params!=null) for(Map.Entry<String,String> e:params.entrySet())
      b.addQueryParameter(e.getKey(),e.getValue());
    return exec(req(b.build().toString(),headers).build()).getBody(); }
  private static FormBody form(Map<String,String> params){
    FormBody.Builder b=new FormBody.Builder();
    if(params!=null) for(Map.Entry<String,String> e:params.entrySet())
      b.add(e.getKey(),e.getValue()==null?"":e.getValue());
    return b.build(); }
  public static String post(String url,Map<String,String> params){
    return post(url,params,null); }
  public static String post(String url,Map<String,String> params,Map<String,String> headers){
    return exec(req(url,headers).post(form(params)).build()).getBody(); }
  public static String post(String a,String b,String c){
    if(b!=null&&(b.startsWith("http"))&&(a==null||a.contains("proxy")||!a.startsWith("http")))
      return postJson(b,c,null).getBody();
    Map<String,String> h=new HashMap<>(); h.put("Content-Type","application/json");
    return exec(req(a,h).post(RequestBody.create(c==null?"":c,
      MediaType.parse("application/json"))).build()).getBody(); }
  public static OkResult postJson(String url,String json){ return postJson(url,json,null); }
  public static OkResult postJson(String url,String json,Map<String,String> headers){
    Map<String,String> h=new HashMap<>();
    if(headers!=null)h.putAll(headers);
    h.putIfAbsent("Content-Type","application/json; charset=utf-8");
    return exec(req(url,h).post(RequestBody.create(json==null?"":json,
      MediaType.parse("application/json; charset=utf-8"))).build()); }
  public static OkResult post(String url,String body,Map<String,String> headers){
    String ct=headers==null?null:headers.getOrDefault("Content-Type","text/plain");
    return exec(req(url,headers).post(RequestBody.create(body==null?"":body,
      MediaType.parse(ct==null?"text/plain":ct))).build()); }
}

