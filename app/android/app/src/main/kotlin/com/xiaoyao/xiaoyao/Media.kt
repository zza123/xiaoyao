package com.xiaoyao.xiaoyao

import android.app.Activity
import android.content.Intent
import android.graphics.*
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import androidx.core.content.FileProvider
import com.googlecode.tesseract.android.TessBaseAPI
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.*
import java.util.concurrent.Executors

class Media(private val activity:Activity) {
    private val worker=Executors.newSingleThreadExecutor()
    private var pending:MethodChannel.Result?=null
    private val cameraDir=File(activity.cacheDir,"capture")
    private var photo:File?=null
    private fun finish(value:Any?=null, error:String?=null) {
        val reply=pending
        pending=null
        photo?.delete()
        photo=null
        if(error==null) reply?.success(value) else reply?.error(error,error,null)
    }
    fun dispose() { worker.shutdown() }
    private fun work(block:()->Any) {
        worker.execute {
            try {
                val output=block()
                activity.runOnUiThread {finish(output)}
            } catch (_:Exception) {
                activity.runOnUiThread {finish(error="invalid")}
            } catch (_:LinkageError) {
                activity.runOnUiThread {finish(error="engine")}
            }
        }
    }
    fun handle(call:MethodCall,result:MethodChannel.Result) {
        if(pending!=null){result.error("busy",null,null);return}
        pending=result
        try {
            when(call.method) {
                "camera" -> {
                    cameraDir.mkdirs()
                    cameraDir.listFiles()?.filter { it.name.startsWith("box-") && it.lastModified()<System.currentTimeMillis()-86400000L }?.forEach{it.delete()}
                    val target=File.createTempFile("box-",".jpg",cameraDir)
                    photo=target
                    val uri=FileProvider.getUriForFile(activity,activity.packageName+".camera",target)
                    activity.startActivityForResult(Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                        .putExtra(MediaStore.EXTRA_OUTPUT,uri)
                        .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION),811)
                }
                "image","pdf" -> activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type=if(call.method=="pdf") "application/pdf" else "image/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                },if(call.method=="pdf") 813 else 812)
                "page" -> work { page(call.argument<ByteArray>("bytes")!!,call.argument<Int>("index")!!) }
                "ocr" -> work { recognize(call.arguments as ByteArray) }
                else -> finish(error="unknown")
            }
        } catch (_:Exception){finish(error="unavailable")}
    }
    fun onResult(code:Int,status:Int,intent:Intent?):Boolean {
        if(code !in 811..813) return false
        if(pending==null) return true
        if(status!=Activity.RESULT_OK){finish();return true}
        work {
            val input=if(code==811) photo!!.inputStream() else {
                val uri=intent?.data!!
                require(uri.scheme=="content")
                activity.contentResolver.openInputStream(uri)!!
            }
            val limit=if(code==813) 1400000 else 16000000
            val bytes=input.use {
                val out=ByteArrayOutputStream()
                val buf=ByteArray(16384)
                while(true) {
                    val n=it.read(buf)
                    if(n<0)break
                    require(out.size()+n<=limit)
                    out.write(buf,0,n)
                }
                out.toByteArray()
            }
            if(code==813){page(bytes,0); bytes} else {
                val bitmap=decode(bytes)
                val out=ByteArrayOutputStream()
                try {
                    for (q in listOf(88,75,60,45)) {
                        out.reset()
                        bitmap.compress(Bitmap.CompressFormat.JPEG,q,out)
                        if(out.size()<=1400000) break
                    }
                    require(out.size() in 1..1400000)
                    out.toByteArray()
                } finally {bitmap.recycle()}
            }
        }
        return true
    }
    private fun decode(bytes:ByteArray):Bitmap {
        val opts=BitmapFactory.Options()
        opts.inJustDecodeBounds=true
        BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts)
        require(opts.outWidth>0 && opts.outHeight>0)
        opts.inJustDecodeBounds=false
        while(maxOf(opts.outWidth,opts.outHeight)/opts.inSampleSize.coerceAtLeast(1)>2400) {
            opts.inSampleSize=opts.inSampleSize.coerceAtLeast(1)*2
        }
        val img=BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts)!!
        val exif=runCatching {
            android.media.ExifInterface(bytes.inputStream()).getAttributeInt("Orientation",1)
        }.getOrDefault(1)
        val rotation=when(exif){3->180f;6->90f;8->270f;else->return img}
        return Bitmap.createBitmap(img,0,0,img.width,img.height,Matrix().apply{postRotate(rotation)},true).also { if(it!==img)img.recycle() }
    }
    private fun recognize(bytes:ByteArray):String {
        val dir=File(activity.filesDir,"ocr")
        val data=File(dir,"tessdata/chi_sim.traineddata")
        if(data.length()!=2469156L){
            data.parentFile!!.mkdirs()
            activity.assets.open("ocr/chi_sim.traineddata").use { src->data.outputStream().use { src.copyTo(it) } }
        }
        val api=TessBaseAPI()
        val bitmap=decode(bytes)
        try {
            check(api.init(dir.absolutePath+"/","chi_sim"))
            api.setPageSegMode(11)
            api.setImage(bitmap)
            return api.getUTF8Text().orEmpty().trim().take(4000)
        } finally {api.recycle();bitmap.recycle()}
    }
    private fun page(data:ByteArray,index:Int):Map<String,Any>{
        val file=File.createTempFile("leaflet",".pdf",activity.cacheDir)
        try {
            file.writeBytes(data)
            val fd=ParcelFileDescriptor.open(file,ParcelFileDescriptor.MODE_READ_ONLY)
            file.delete()
            fd.use {
                PdfRenderer(fd).use { doc ->
                    doc.openPage(index).use { p ->
                        val scale=2100.0/maxOf(p.width,p.height)
                        val bitmap=Bitmap.createBitmap((p.width*scale).toInt(),(p.height*scale).toInt(),Bitmap.Config.ARGB_8888)
                        try{
                            bitmap.eraseColor(Color.WHITE)
                            p.render(bitmap,null,null,PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            val out=ByteArrayOutputStream()
                            bitmap.compress(Bitmap.CompressFormat.JPEG,90,out)
                            return mapOf("bytes" to out.toByteArray(),"count" to doc.pageCount)
                        }finally{bitmap.recycle()}
                    }
                }
            }
        } finally {file.delete()}
    }
}
