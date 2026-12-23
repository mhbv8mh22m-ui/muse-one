package com.github.catvod.utils;

import java.nio.charset.StandardCharsets; import java.security.MessageDigest;
import java.util.*; import java.util.regex.*;
public class Util {
  public static final Pattern patternQuark=Pattern.compile(
    "https?://pan\\.quark\\.cn/s/[\\w-]+");
  public static final Pattern patternAli=Pattern.compile(
    "https?://www\\.(aliyundrive|alipan)\\.com/s/[\\w-]+");
  public static final Pattern pattern115=Pattern.compile(
    "https?://115\\.com/s/[\\w-]+");
  public static final Pattern patternUc=Pattern.compile(
    "https?://drive\\.uc\\.cn/s/[\\w-]+");
  public static String base64Encode(String s){
    return Base64.getEncoder().encodeToString(s.getBytes(StandardCharsets.UTF_8));}
  public static String base64Decode(String s){
    try{return new String(Base64.getDecoder().decode(s.trim()),StandardCharsets.UTF_8);}
    catch(Exception e){try{return new String(Base64.getMimeDecoder().decode(s),
      StandardCharsets.UTF_8);}catch(Exception e2){return "";}}}
  public static String md5(String s){
    try{byte[] d=MessageDigest.getInstance("MD5").digest(s.getBytes(StandardCharsets.UTF_8));
      StringBuilder sb=new StringBuilder();
      for(byte b:d)sb.append(String.format("%02x",b)); return sb.toString();
    }catch(Exception e){return "";}}
  public static String findByRegex(Pattern p,String src,int group){
    if(src==null)return ""; Matcher m=p.matcher(src);
    return m.find()?m.group(group):"";}
  public static String findByRegex(String regex,String src,int group){
    return findByRegex(Pattern.compile(regex),src,group);}
  public static boolean isVip(String flag){
    return flag!=null&&flag.toLowerCase().matches(".*(vip|qq|iqiyi|youku|mgtv|bilibili).*");}
  public static String getString(String s){return s==null?"":s;}
}

