package com.github.catvod.bean;

public class Vod {
  private String vod_id,vod_name,vod_pic,vod_remarks,vod_year,vod_area,
    vod_actor,vod_director,vod_content,vod_play_from,vod_play_url,
    type_name,vod_tag,vod_lang,vod_score,vod_state,vod_sub;
  public Vod(){} public Vod(String id,String name,String pic){
    vod_id=id;vod_name=name;vod_pic=pic;}
  public Vod(String id,String name,String pic,String remarks){
    vod_id=id;vod_name=name;vod_pic=pic;vod_remarks=remarks;}
  public String getVodId(){return vod_id;} public void setVodId(String v){vod_id=v;}
  public String getVodName(){return vod_name;} public void setVodName(String v){vod_name=v;}
  public String getVodPic(){return vod_pic;} public void setVodPic(String v){vod_pic=v;}
  public String getVodRemarks(){return vod_remarks;} public void setVodRemarks(String v){vod_remarks=v;}
  public String getVodYear(){return vod_year;} public void setVodYear(String v){vod_year=v;}
  public String getVodArea(){return vod_area;} public void setVodArea(String v){vod_area=v;}
  public String getVodActor(){return vod_actor;} public void setVodActor(String v){vod_actor=v;}
  public String getVodDirector(){return vod_director;} public void setVodDirector(String v){vod_director=v;}
  public String getVodContent(){return vod_content;} public void setVodContent(String v){vod_content=v;}
  public String getVodPlayFrom(){return vod_play_from;} public void setVodPlayFrom(String v){vod_play_from=v;}
  public String getVodPlayUrl(){return vod_play_url;} public void setVodPlayUrl(String v){vod_play_url=v;}
  public String getTypeName(){return type_name;} public void setTypeName(String v){type_name=v;}
  public String getVodTag(){return vod_tag;} public void setVodTag(String v){vod_tag=v;}
  public String getVodLang(){return vod_lang;} public void setVodLang(String v){vod_lang=v;}
  public String getVodScore(){return vod_score;} public void setVodScore(String v){vod_score=v;}
  public String getVodState(){return vod_state;} public void setVodState(String v){vod_state=v;}
  public String getVodSub(){return vod_sub;} public void setVodSub(String v){vod_sub=v;}
}

