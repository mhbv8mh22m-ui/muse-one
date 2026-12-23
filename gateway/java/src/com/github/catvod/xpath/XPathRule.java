package com.github.catvod.xpath;

import com.google.gson.*; import java.util.*;
public class XPathRule {
  private String homeUrl,cateUrl,detailUrl,searchUrl,playUrl;
  private String homeVodNode,homeVodName,homeVodId,homeVodImg,homeVodMark;
  private String cateNode,cateName,cateId,cateVodNode,cateVodName,cateVodId,
    cateVodImg,cateVodMark,dtNode,dtName,dtImg,dtCate,dtYear,dtArea,dtMark,
    dtActor,dtDirector,dtDesc,dtFromNode,dtFromName,dtUrlNode,dtUrlSubNode,
    dtUrlId,dtUrlName,searchVodNode,searchVodName,searchVodId,searchVodImg,
    searchVodMark;
  private Map<String,Object> filter;
  public static XPathRule fromJson(String json){
    try{return new Gson().fromJson(json,XPathRule.class);}
    catch(Exception e){return new XPathRule();}}
  private String n(String s){return s==null?"":s;}
  public String getHomeUrl(){return n(homeUrl);} public String getCateUrl(){return n(cateUrl);}
  public String getDetailUrl(){return n(detailUrl);} public String getSearchUrl(){return n(searchUrl);}
  public String getPlayUrl(){return n(playUrl);}
  public String getHomeVodNode(){return n(homeVodNode);}
  public String getHomeVodName(){return n(homeVodName);}
  public String getHomeVodId(){return n(homeVodId);}
  public String getHomeVodImg(){return n(homeVodImg);}
  public String getHomeVodMark(){return n(homeVodMark);}
  public String getCateNode(){return n(cateNode);} public String getCateName(){return n(cateName);}
  public String getCateId(){return n(cateId);}
  public String getCateIdR(String id){return id;}
  public String getCateVodNode(){return n(cateVodNode);}
  public String getCateVodName(){return n(cateVodName);}
  public String getCateVodId(){return n(cateVodId);}
  public String getCateVodImg(){return n(cateVodImg);}
  public String getCateVodMark(){return n(cateVodMark);}
  public String getDtNode(){return n(dtNode);} public String getDtName(){return n(dtName);}
  public String getDtImg(){return n(dtImg);} public String getDtCate(){return n(dtCate);}
  public String getDtYear(){return n(dtYear);} public String getDtArea(){return n(dtArea);}
  public String getDtMark(){return n(dtMark);} public String getDtActor(){return n(dtActor);}
  public String getDtDirector(){return n(dtDirector);} public String getDtDesc(){return n(dtDesc);}
  public String getDtFromNode(){return n(dtFromNode);}
  public String getDtFromName(){return n(dtFromName);}
  public String getDtUrlNode(){return n(dtUrlNode);}
  public String getDtUrlSubNode(){return n(dtUrlSubNode);}
  public String getDtUrlId(){return n(dtUrlId);} public String getDtUrlName(){return n(dtUrlName);}
  public String getSearchVodNode(){return n(searchVodNode);}
  public String getSearchVodName(){return n(searchVodName);}
  public String getSearchVodId(){return n(searchVodId);}
  public String getSearchVodImg(){return n(searchVodImg);}
  public String getSearchVodMark(){return n(searchVodMark);}
  public Map<String,Object> getFilter(){return filter;}
}

