package com.xiaoyao.xiaoyao

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color
import android.graphics.Paint
import android.graphics.pdf.PdfDocument
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class Documents(private val activity: Activity) {
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var outbound: ByteArray? = null

    private fun finish(value: Any? = null, error: String? = null) {
        val result = pending
        outbound = null
        pending = null
        if (error == null) result?.success(value) else result?.error(error, error, null)
    }

    private fun work(job: () -> Any?) {
        worker.execute {
            try {
                val value = job()
                activity.runOnUiThread { finish(value) }
            } catch (e: Exception) {
                activity.runOnUiThread { finish(error = "operation_failed") }
            }
        }
    }

    @Suppress("DEPRECATION")
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) { result.error("busy",null,null); return }
        pending = result
        try {
            when(call.method) {
                "authenticate" -> {
                    val manager = activity.getSystemService(KeyguardManager::class.java)
                    val intent = manager.createConfirmDeviceCredentialIntent("小药助手","请验证身份以管理用药数据")
                    if(intent == null) finish(error="no_lock") else activity.startActivityForResult(intent,804)
                }
                "protect","unprotect" -> {
                    if (Build.VERSION.SDK_INT < 26) { finish(error="requires_26"); return }
                    work { PortableFiles.transform(call.method=="protect",call.argument<ByteArray>("bytes")!!,call.argument<String>("password")!!) }
                }
                "open" -> activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type = "*/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                },805)
                "save" -> {
                    outbound = call.argument<ByteArray>("bytes")!!
                    activity.startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        type = call.argument<String>("mime")!!
                        addCategory(Intent.CATEGORY_OPENABLE)
                        putExtra(Intent.EXTRA_TITLE,call.argument<String>("name"))
                        putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                    },806)
                }
                "xlsx","pdf" -> work {
                    val rows=call.argument<List<List<String>>>("rows")!!
                    if(call.method=="xlsx") PortableFiles.xlsx(rows) else pdf(rows)
                }
                else -> finish(error="unknown")
            }
        } catch(e:Exception) { finish(error="unavailable") }
    }

    fun onResult(request:Int, code:Int, data:Intent?):Boolean {
        if(request !in 804..806) return false
        if(pending==null) return true
        if(code!=Activity.RESULT_OK) { finish();return true }
        if(request==804) { finish(true);return true }
        val uri=data?.data
        if(uri==null || uri.scheme!="content") { finish(error="invalid_document");return true }
        val resolver=activity.contentResolver
        work {
            if(request==805) {
                resolver.openInputStream(uri)!!.use { input ->
                    val buf=ByteArray(16384)
                    val out=ByteArrayOutputStream()
                    while(true) {
                        val n=input.read(buf)
                        if(n<0) break
                        require(out.size()+n<=PortableFiles.MAX)
                        out.write(buf,0,n)
                    }
                    out.toByteArray()
                }
            } else {
                resolver.openOutputStream(uri,"wt")!!.use { it.write(outbound!!) }
                true
            }
        }
        return true
    }

    private fun pdf(rows:List<List<String>>):ByteArray {
        val out=ByteArrayOutputStream()
        val doc=PdfDocument()
        val ink=Paint(Paint.ANTI_ALIAS_FLAG)
        var page:PdfDocument.Page?=null
        var number=0
        var y=0f
        fun start() {
            page?.let { doc.finishPage(it) }
            page=doc.startPage(PdfDocument.PageInfo.Builder(842,595,++number).create())
            ink.textSize=18f
            ink.color=Color.rgb(5,95,82)
            page!!.canvas.drawText("小药助手   /   用药记录",28f,36f,ink)
            ink.textSize=10f
            page!!.canvas.drawText("第 $number 页",764f,35f,ink)
            page!!.canvas.drawText("仅列已记录的项目，空缺不代表漏服。时间按导出设备本地时区显示。",28f,574f,ink)
            y=65f
        }
        try {
            start()
            for(row in rows.drop(1)) {
                val summary=listOf(row[0]+"   "+row[1]+"   "+row[2]+"   ·   "+row[6],
                    "计划量 "+row[3]+"    实际量 "+row[4]+"    服用时间 "+row[5]+"    记录时间 "+row[7])+
                    (if(row[8].isBlank()) emptyList() else listOf("备注  "+row[8]))
                val lines=mutableListOf<String>()
                ink.textSize=11f
                for(line in summary) {
                    var s=line.replace('\n',' ')
                    while(s.isNotEmpty()){
                        val n=ink.breakText(s,true,775f,null).coerceAtLeast(1)
                        lines.add(s.take(n))
                        s=s.drop(n)
                    }
                }
                if(y+lines.size*16>550) start()
                ink.textSize=11f
                lines.forEachIndexed { index,line ->
                    if(y>550){start();ink.textSize=11f}
                    ink.color=if(index==0) Color.rgb(5,95,82) else Color.DKGRAY
                    page!!.canvas.drawText(line,28f,y,ink)
                    y+=16
                }
                y+=10
            }
            doc.finishPage(page!!)
            page=null
            doc.writeTo(out)
        } finally {
            page?.let { doc.finishPage(it) }
            doc.close()
        }
        return out.toByteArray()
    }
    fun dispose(){worker.shutdown()}
}
