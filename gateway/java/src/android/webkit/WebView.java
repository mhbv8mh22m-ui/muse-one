package android.webkit;

import android.content.Context; import android.view.View;
public class WebView extends View {
  public WebView(){} public WebView(Context c){super(c);}
  public WebSettings getSettings(){return new WebSettings();}
  public void setWebViewClient(WebViewClient c){}
  public void loadUrl(String u){throw new UnsupportedOperationException("网关无 WebView");}
  public void evaluateJavascript(String s,Object cb){}
  public void addJavascriptInterface(Object o,String n){}
  public void destroy(){}
}

