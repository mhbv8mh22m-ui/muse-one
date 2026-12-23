package com.github.catvod.bean;

import java.util.*;
public class Filter {
  private String key, name; private List<Value> value;
  public Filter(){} public Filter(String k,String n,List<Value> v){key=k;name=n;value=v;}
  public String getKey(){return key;} public void setKey(String v){key=v;}
  public String getName(){return name;} public void setName(String v){name=v;}
  public List<Value> getValue(){return value;} public void setValue(List<Value> v){value=v;}
  public static class Value { private String n,v;
    public Value(){} public Value(String n,String v){this.n=n;this.v=v;}
    public String getN(){return n;} public void setN(String x){n=x;}
    public String getV(){return v;} public void setV(String x){v=x;} }
}

