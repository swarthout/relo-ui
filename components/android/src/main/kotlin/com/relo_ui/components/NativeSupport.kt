package com.relo_ui.components

import android.content.Context
import android.graphics.*
import android.os.*
import android.text.*
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.BaseInputConnection
import android.widget.*
import com.relo_ui.core.ReloError
import com.relo_ui.views.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import kotlin.math.*

@Serializable private data class OTPProps(val value:String,val label:String,val length:Int=6,val enabled:Boolean=true,val pattern:String="numeric",val gap:Double=8.0,val radius:Double=6.0,val validationMessage:String?=null)
@Serializable private data class TimerProps(val value:Boolean,val duration:Double,val paused:Boolean=false)
private fun otpValid(p:OTPProps){if(p.length !in 1..12||p.value.length>p.length||p.pattern !in setOf("numeric","alphanumeric")||p.gap !in 0.0..32.0||p.radius !in 0.0..32.0||p.value.any {it !in '0'..'9'&&(p.pattern!="alphanumeric"||it !in 'A'..'Z'&&it !in 'a'..'z')})throw ReloError("invalidArguments","Invalid OTP props")}
internal fun installViews(runtime:ViewRuntime) {
    runtime.viewComponent<OTPProps>("RcNativeOTP",::otpValid) {context,emit->OTPAdapter(context,emit)}.hostingChildren(1).event("change").event("complete")
    runtime.viewComponent<TimerProps>("RcNativeTimer",{if(it.duration !in 0.0..60000.0)throw ReloError("invalidArguments","Timer duration limit")}) {context,emit->TimerAdapter(context,emit)}.event("change")
}
private class OTPAdapter(context:Context,var emit:(String,JsonElement)->Unit):NativeContainerViewAdapter<OTPProps> {
    private var props=OTPProps("","");private var patching=false
    private val buffer=EditText(context)
    override val childContainer=FrameLayout(context)
    private val glyphs=object:View(context){private val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply {textAlign=Paint.Align.CENTER;typeface=Typeface.MONOSPACE};override fun onDraw(canvas:Canvas){val density=resources.displayMetrics.density;val gap=props.gap.toFloat()*density;val cell=max(0f,(width-gap*(props.length-1))/props.length);paint.textSize=14*resources.displayMetrics.scaledDensity;paint.color=if(props.validationMessage.isNullOrEmpty())if(resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK==android.content.res.Configuration.UI_MODE_NIGHT_YES)Color.WHITE else Color.BLACK else Color.RED;val slots=nativeLayoutParts(childContainer,"otp-slot");val slotOrigin=IntArray(2);val glyphOrigin=IntArray(2);getLocationOnScreen(glyphOrigin);val text=buffer.text.toString();val active=buffer.selectionStart.coerceIn(0,props.length-1);for(i in 0 until props.length){val visual=if(layoutDirection==LAYOUT_DIRECTION_RTL)props.length-i-1 else i;var x=visual*(cell+gap);var y=6*density;var slotWidth=cell;var slotHeight=height-12*density;if(slots.size==props.length){val slot=slots[i];slot.getLocationOnScreen(slotOrigin);x=(slotOrigin[0]-glyphOrigin[0]).toFloat();y=(slotOrigin[1]-glyphOrigin[1]).toFloat();slotWidth=slot.width.toFloat();slotHeight=slot.height.toFloat()};if(buffer.hasFocus()&&i==active){paint.style=Paint.Style.STROKE;paint.strokeWidth=2*density;canvas.drawRoundRect(x,y,x+slotWidth,y+slotHeight,props.radius.toFloat()*density,props.radius.toFloat()*density,paint)};paint.style=Paint.Style.FILL;val value=if(i<text.length)text[i].toString()else if(buffer.hasFocus()&&i==active)"│"else"";canvas.drawText(value,x+slotWidth/2,y+slotHeight/2-(paint.ascent()+paint.descent())/2,paint)}}}
    override val view=object:FrameLayout(context){override fun onMeasure(w:Int,h:Int){val density=resources.displayMetrics.density;val width=resolveSize(((props.length*32+(props.length-1)*props.gap)*density).toInt(),w);val height=resolveSize(max(48*density,buffer.textSize+24*density).toInt(),h);super.onMeasure(MeasureSpec.makeMeasureSpec(width,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(height,MeasureSpec.EXACTLY))};override fun onVisibilityAggregated(visible:Boolean){super.onVisibilityAggregated(visible);if(!visible)buffer.clearFocus()}}
    init {
        view.addView(childContainer,FrameLayout.LayoutParams(-1,-1));view.addView(glyphs,FrameLayout.LayoutParams(-1,-1));view.addView(buffer,FrameLayout.LayoutParams(-1,-1));buffer.background=null;buffer.setTextColor(Color.TRANSPARENT);buffer.setHintTextColor(Color.TRANSPARENT);buffer.isCursorVisible=false;buffer.isSingleLine=true;buffer.setPadding(0,0,0,0);buffer.addTextChangedListener(object:TextWatcher {override fun beforeTextChanged(s:CharSequence?,start:Int,count:Int,after:Int){};override fun onTextChanged(s:CharSequence?,start:Int,before:Int,count:Int){};override fun afterTextChanged(s:Editable?){if(patching||s==null||BaseInputConnection.getComposingSpanStart(s)>=0)return;val value=s.toString();glyphs.invalidate();emit("change",buildJsonObject {put("value",value)});if(value.length==props.length)emit("complete",buildJsonObject {put("value",value)})}});buffer.setOnFocusChangeListener {_,_->glyphs.invalidate()};childContainer.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS;glyphs.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    override fun update(props:OTPProps) {
        this.props=props;buffer.isEnabled=props.enabled;buffer.contentDescription=listOfNotNull(props.label,props.validationMessage).joinToString(". ");val inputType=if(props.pattern=="alphanumeric")InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS else InputType.TYPE_CLASS_NUMBER;if(buffer.inputType!=inputType)buffer.inputType=inputType
        if(Build.VERSION.SDK_INT>=26)buffer.setAutofillHints("smsOTPCode")
        buffer.filters=arrayOf(InputFilter {source,start,end,dest,dstart,dend->val clean=source.subSequence(start,end).filter {it!=' '&&it!='-'};if(clean.any {it !in '0'..'9'&&(props.pattern!="alphanumeric"||it !in 'A'..'Z'&&it !in 'a'..'z')})"" else clean.take(max(0,props.length-(dest.length-(dend-dstart)))).let {if(it==source.subSequence(start,end).toString())null else it}})
        if(BaseInputConnection.getComposingSpanStart(buffer.text)<0&&buffer.text.toString()!=props.value){val cursor=buffer.selectionStart.coerceIn(0,props.value.length);patching=true;buffer.setText(props.value);buffer.setSelection(cursor);patching=false};glyphs.invalidate()
    }
    override fun setVisible(visible:Boolean){if(!visible)buffer.clearFocus()}
    override fun release(){buffer.clearFocus();emit={_,_->}}
}
private class TimerAdapter(context:Context,var emit:(String,JsonElement)->Unit):NativeViewAdapter<TimerProps> {
    private val handler=Handler(Looper.getMainLooper());private var last:TimerProps?=null;private var remaining=0L;private var deadline:Long?=null;private var visible=true;private var expired=false
    override val view=object:View(context){override fun onMeasure(w:Int,h:Int){setMeasuredDimension(0,0)};override fun onVisibilityAggregated(value:Boolean){super.onVisibilityAggregated(value);setVisible(value)}}
    private val fire=Runnable {deadline=null;expired=true;emit("change",buildJsonObject {put("value",false)})}
    override fun update(props:TimerProps){val before=last;last=props;if(!props.value){handler.removeCallbacks(fire);deadline=null;expired=false;return};if(before?.value!=true||before.duration!=props.duration){handler.removeCallbacks(fire);deadline=null;remaining=props.duration.toLong();expired=false};if(props.paused||!visible){deadline?.let {remaining=max(0,it-SystemClock.elapsedRealtime())};handler.removeCallbacks(fire);deadline=null;return};if(deadline==null&&!expired){deadline=SystemClock.elapsedRealtime()+remaining;handler.postDelayed(fire,remaining)}}
    override fun setVisible(visible:Boolean){if(this.visible==visible)return;this.visible=visible;last?.let(::update)}
    override fun release(){handler.removeCallbacks(fire);deadline=null;emit={_,_->}}
}
