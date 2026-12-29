package android.util;

public interface AttributeSet {
  int getAttributeCount();
  String getAttributeName(int index);
  String getAttributeValue(int index);
  String getAttributeValue(String namespace, String name);
  int getAttributeIntValue(String namespace, String name, int def);
}
