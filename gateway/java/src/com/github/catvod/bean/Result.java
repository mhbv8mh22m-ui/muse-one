package com.github.catvod.bean;

import com.google.gson.*; import java.util.*;
public class Result {
  private List<Class> _class; private List<Vod> list;
  private Map<String,List<Filter>> filters;
  private Integer page,pagecount,limit,total;
  private String url,parse,jx,flag,header;
  private static final Gson GSON=new GsonBuilder().disableHtmlEscaping().create();
  private String toJson(){
    JsonObject o=new JsonObject();
    if(_class!=null)o.add("class",GSON.toJsonTree(_class));
    if(list!=null)o.add("list",GSON.toJsonTree(list));
    if(filters!=null)o.add("filters",GSON.toJsonTree(filters));
    if(page!=null){o.addProperty("page",page);o.addProperty("pagecount",pagecount);
      o.addProperty("limit",limit);o.addProperty("total",total);}
    if(url!=null)o.addProperty("url",url);
    if(parse!=null)o.addProperty("parse",Integer.parseInt(parse));
    if(jx!=null)o.addProperty("jx",Integer.parseInt(jx));
    if(flag!=null)o.addProperty("flag",flag);
    return GSON.toJson(o);}
  public static String string(List<Class> classes,List<Vod> list){
    Result r=new Result();r._class=classes;r.list=list;return r.toJson();}
  public static String string(List<Class> classes,Map<String,List<Filter>> filters){
    Result r=new Result();r._class=classes;r.filters=filters;return r.toJson();}
  public static String string(List<Class> classes,List<Vod> list,
      Map<String,List<Filter>> filters){
    Result r=new Result();r._class=classes;r.list=list;r.filters=filters;return r.toJson();}
  public static String string(List<Vod> list){
    Result r=new Result();r.list=list;return r.toJson();}
  public static String string(Vod vod){
    Result r=new Result();r.list=Arrays.asList(vod);return r.toJson();}
  public static String string(int page,int pagecount,int limit,int total,List<Vod> list){
    Result r=new Result();r.page=page;r.pagecount=pagecount;r.limit=limit;
    r.total=total;r.list=list;return r.toJson();}
  public static String string(String url){
    Result r=new Result();r.url=url;r.parse="0";return r.toJson();}
  public static Result get(){return new Result();}
  public Result vod(List<Vod> v){list=v;return this;}
  public Result classes(List<Class> v){_class=v;return this;}
  public Result filters(Map<String,List<Filter>> v){filters=v;return this;}
  public Result page(int p,int pc,int l,int t){page=p;pagecount=pc;limit=l;total=t;return this;}
  public String toString(){return toJson();}
}

