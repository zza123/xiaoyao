package com.xiaoyao.xiaoyao;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import java.util.zip.*;
import javax.crypto.*;
import javax.crypto.spec.*;

public final class PortableFiles {
    private static final byte[] MAGIC = "XYAO0001".getBytes(StandardCharsets.US_ASCII);
    private static final int SALT = 16, NONCE = 12, HEADER = 8 + SALT + NONCE;
    public static final int MAX = 16 * 1024 * 1024;
    private PortableFiles() {}

    public static byte[] transform(boolean encrypt, byte[] data, String password) throws GeneralSecurityException {
        if (data.length > MAX || password.length() < 8) throw new IllegalArgumentException();
        byte[] header;
        if (encrypt) {
            if (data.length > MAX - HEADER - 16) throw new IllegalArgumentException();
            header = new byte[HEADER];
            new SecureRandom().nextBytes(header);
            System.arraycopy(MAGIC, 0, header, 0, MAGIC.length);
        } else {
            if (data.length < HEADER + 16 || !Arrays.equals(MAGIC, Arrays.copyOf(data, MAGIC.length))) {
                throw new GeneralSecurityException();
            }
            header = Arrays.copyOf(data, HEADER);
        }
        PBEKeySpec spec = new PBEKeySpec(password.toCharArray(), Arrays.copyOfRange(header,8,8+SALT),600000,256);
        byte[] key;
        try {
            key = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
        } finally { spec.clearPassword(); }
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(encrypt ? Cipher.ENCRYPT_MODE : Cipher.DECRYPT_MODE,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,header,HEADER-NONCE,NONCE));
            cipher.updateAAD(header);
            if (!encrypt) return cipher.doFinal(data, HEADER, data.length-HEADER);
            byte[] payload = cipher.doFinal(data);
            byte[] result = Arrays.copyOf(header,HEADER+payload.length);
            System.arraycopy(payload,0,result,HEADER,payload.length);
            return result;
        } finally { Arrays.fill(key,(byte)0); }
    }

    private static void put(ZipOutputStream zip,String name,String body) throws IOException {
        zip.putNextEntry(new ZipEntry(name));
        zip.write(body.getBytes(StandardCharsets.UTF_8));
        zip.closeEntry();
    }

    // Inline strings keep names, notes and formula-like text literal.
    public static byte[] xlsx(List<? extends List<String>> rows) throws IOException {
        ByteArrayOutputStream bytes=new ByteArrayOutputStream();
        try(ZipOutputStream zip=new ZipOutputStream(bytes)) {
            String main="http://schemas.openxmlformats.org/spreadsheetml/2006/main";
            String rel="http://schemas.openxmlformats.org/officeDocument/2006/relationships";
            String packageRel="<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\""+rel+"/";
            put(zip,"[Content_Types].xml","<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>");
            put(zip,"_rels/.rels",packageRel+"officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>");
            put(zip,"xl/workbook.xml","<workbook xmlns=\""+main+"\" xmlns:r=\""+rel+"\"><sheets><sheet name=\"用药记录\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>");
            put(zip,"xl/_rels/workbook.xml.rels",packageRel+"worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>");
            StringBuilder sheet=new StringBuilder("<worksheet xmlns=\""+main+"\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" state=\"frozen\"/></sheetView></sheetViews><cols><col min=\"1\" max=\"8\" width=\"24\" customWidth=\"1\"/><col min=\"9\" max=\"9\" width=\"50\" customWidth=\"1\"/></cols><sheetData>");
            int n=0;
            for(List<String> row:rows) {
                sheet.append("<row r=\"").append(++n).append("\">");
                int i=0;
                for(String val:row) {
                    sheet.append("<c r=\"").append((char)('A'+i++)).append(n).append("\" t=\"inlineStr\"><is><t xml:space=\"preserve\">")
                        .append(val.replaceAll("[\\x00-\\x08\\x0B\\x0C\\x0E-\\x1F]","").replace("&","&amp;").replace("<","&lt;").replace(">","&gt;"))
                        .append("</t></is></c>");
                }
                sheet.append("</row>");
            }
            put(zip,"xl/worksheets/sheet1.xml",sheet.append("</sheetData><autoFilter ref=\"A1:I"+n+"\"/></worksheet>").toString());
        }
        return bytes.toByteArray();
    }
}
