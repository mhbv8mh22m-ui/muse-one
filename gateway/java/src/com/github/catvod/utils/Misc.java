package com.github.catvod.utils;

import java.util.regex.*;
public class Misc {
  public static boolean isVip(String flag){return Util.isVip(flag);}
  public static String fixUrl(String base,String rel){
    try{return new java.net.URL(new java.net.URL(base),rel).toString();}
    catch(Exception e){return rel;}}
  public static String parseTime(String s){return s==null?"":s;}
}

