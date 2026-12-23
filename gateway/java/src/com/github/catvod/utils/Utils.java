package com.github.catvod.utils;

import java.nio.charset.*;
public class Utils {
  public static boolean isSub(String url){
    return url!=null&&(url.contains(".srt")||url.contains(".vtt")
      ||url.contains(".ass")||url.contains("subtitle"));}
  public static byte[] toUtf8(byte[] bytes){
    String s=new String(bytes,StandardCharsets.UTF_8);
    return s.getBytes(StandardCharsets.UTF_8);}
  public static String md5(String s){return Util.md5(s);}
  public static String base64Decode(String s){return Util.base64Decode(s);}
  public static String base64Encode(String s){return Util.base64Encode(s);}
}

