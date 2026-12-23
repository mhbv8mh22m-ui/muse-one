package com.github.catvod.utils;

import com.google.gson.*; import java.lang.reflect.Type;
public class Json {
  private static final Gson GSON=new GsonBuilder().disableHtmlEscaping().create();
  public static JsonElement parse(String s){
    try{return JsonParser.parseString(s);}catch(Exception e){return new JsonObject();}}
  public static <T> T parseSafe(String s,Type t){
    try{return GSON.fromJson(s,t);}catch(Exception e){return null;}}
  public static <T> T parseSafe(String s,Class<T> c){
    try{return GSON.fromJson(s,c);}catch(Exception e){return null;}}
  public static String toJson(Object o){return GSON.toJson(o);}
  public static Gson gson(){return GSON;}
}

