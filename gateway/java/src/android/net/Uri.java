package android.net;

import java.net.*;
public class Uri {
  private final String raw; private Uri(String r){raw=r;}
  public static Uri parse(String s){return new Uri(s==null?"":s);}
  public String toString(){return raw;}
  public String getScheme(){try{return new URI(raw).getScheme();}catch(Exception e){return null;}}
  public String getHost(){try{return new URI(raw).getHost();}catch(Exception e){return null;}}
  public String getPath(){try{return new URI(raw).getPath();}catch(Exception e){return raw;}}
  public String getQueryParameter(String k){
    try{String q=new URI(raw).getQuery(); if(q==null)return null;
      for(String p:q.split("&")){String[] kv=p.split("=",2);
        if(URLDecoder.decode(kv[0],"UTF-8").equals(k))
          return kv.length>1?URLDecoder.decode(kv[1],"UTF-8"):"";}
    }catch(Exception ignored){} return null;}
  public static String encode(String s){try{return URLEncoder.encode(s,"UTF-8");}catch(Exception e){return s;}}
  public static String decode(String s){try{return URLDecoder.decode(s,"UTF-8");}catch(Exception e){return s;}}
}

