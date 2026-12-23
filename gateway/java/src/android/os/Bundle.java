package android.os;

import java.util.*;
public class Bundle { private final HashMap<String,Object> m=new HashMap<>();
  public void putString(String k,String v){m.put(k,v);}
  public String getString(String k){Object v=m.get(k);return v==null?null:v.toString();}
  public void putInt(String k,int v){m.put(k,v);}
  public int getInt(String k){Object v=m.get(k);return v instanceof Number?((Number)v).intValue():0;}
  public boolean containsKey(String k){return m.containsKey(k);} }

