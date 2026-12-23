package com.github.catvod.net;

import java.util.*;
public class OkResult {
  private final int code; private final String body;
  private final Map<String,String> headers;
  public OkResult(int code,String body,Map<String,String> headers){
    this.code=code;this.body=body;this.headers=headers;}
  public int getCode(){return code;} public String getBody(){return body;}
  public Map<String,String> getHeaders(){return headers;}
  public String toString(){return body==null?"":body;}
}

