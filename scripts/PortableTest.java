import com.xiaoyao.xiaoyao.PortableFiles;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.GeneralSecurityException;
import java.util.*;
public class PortableTest {
 public static void main(String[] args)throws Exception {
  String pass="模拟备份密码1234";
  byte[] original="示例药名与记录".getBytes(StandardCharsets.UTF_8);
  byte[] bytes=PortableFiles.transform(true,original,pass);
  if(!Arrays.equals(original,PortableFiles.transform(false,bytes,pass))) throw new AssertionError();
  try {PortableFiles.transform(false,bytes,pass+"0");throw new AssertionError();}catch(GeneralSecurityException ok){}
  bytes[bytes.length-1]^=1;
  try {PortableFiles.transform(false,bytes,pass);throw new AssertionError();}catch(GeneralSecurityException ok){}
  Files.write(Paths.get(args[0]),PortableFiles.xlsx(Arrays.asList(Arrays.asList("时间","成员","药品","计划量","实际量","服药时间","状态","打卡时间","备注"),Arrays.asList("08:00","甲","测试<&>","1 片","0.5 片","08:30","部分","08:45","=1+2"))));
  System.out.println("Portable encrypted round trip, wrong password, corruption and XLSX generation passed");
 }
}
