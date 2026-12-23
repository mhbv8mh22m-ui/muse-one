package com.github.catvod.bean;

import java.util.*;
public class Class {
  private String type_id, type_name, type_flag;
  private List<Filter> filter;
  public Class(){} public Class(String id,String name){type_id=id;type_name=name;}
  public Class(String id,String name,String flag){type_id=id;type_name=name;type_flag=flag;}
  public String getTypeId(){return type_id;} public void setTypeId(String v){type_id=v;}
  public String getTypeName(){return type_name;} public void setTypeName(String v){type_name=v;}
  public String getTypeFlag(){return type_flag;} public void setTypeFlag(String v){type_flag=v;}
  public List<Filter> getFilter(){return filter;} public void setFilter(List<Filter> v){filter=v;}
}

