package android.content.res;

import java.io.*;
public class AssetManager { public InputStream open(String n) throws IOException {
  throw new FileNotFoundException(n); } public String[] list(String p){return new String[0];} }

