package com.xiaoyao.xiaoyao

import android.app.PendingIntent
import android.appwidget.*
import android.content.*
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.*

class TodayWidget:AppWidgetProvider(){
    override fun onUpdate(context:Context,manager:AppWidgetManager,ids:IntArray){
        val prefs=context.getSharedPreferences("privacy",Context.MODE_PRIVATE)
        val today=SimpleDateFormat("yyyy-MM-dd",Locale.US).format(Date())
        val message=when {
            prefs.getBoolean("locked",false) -> "解锁后查看今日计划"
            prefs.getString("day","")!=today -> "打开刷新今日计划"
            else -> prefs.getString("summary","打开核对今日计划")
        }
        val open=PendingIntent.getActivity(context,0,Intent(context,MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val views=RemoteViews(context.packageName,R.layout.today_widget)
        views.setTextViewText(R.id.message,message)
        views.setOnClickPendingIntent(R.id.panel,open)
        for(id in ids)manager.updateAppWidget(id,views)
    }
    companion object {
        fun refresh(context:Context){
            val manager=AppWidgetManager.getInstance(context)
            TodayWidget().onUpdate(context,manager,manager.getAppWidgetIds(ComponentName(context,TodayWidget::class.java)))
        }
    }
}
