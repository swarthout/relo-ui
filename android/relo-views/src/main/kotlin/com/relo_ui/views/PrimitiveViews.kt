package com.relo_ui.views

import android.app.Dialog
import android.content.Context
import android.graphics.*
import android.os.Build
import android.text.*
import android.text.style.*
import android.view.*
import android.widget.*
import com.relo_ui.core.*
import com.relo_ui.core.RenderNode
import kotlinx.serialization.json.*
import kotlin.math.*

internal fun JsonObject.string(name:String,default:String="")=(this[name] as? JsonPrimitive)?.contentOrNull?:default
internal fun JsonObject.number(name:String,default:Double=0.0)=(this[name] as? JsonPrimitive)?.doubleOrNull?:default
internal fun JsonObject.flag(name:String,default:Boolean=false)=(this[name] as? JsonPrimitive)?.booleanOrNull?:default

internal class PathIconView(context:Context):View(context) {
    var color=Color.BLACK
    var props=JsonObject(emptyMap())
    private val path=Path();private val paint=Paint(Paint.ANTI_ALIAS_FLAG)
    fun update(node:RenderNode){props=node.props;path.reset();for(c in (node.decoded as IconGeometry).commands){val v=c.values.map {it.toFloat()};when(c.kind){'M'->path.moveTo(v[0],v[1]);'L'->path.lineTo(v[0],v[1]);'C'->path.cubicTo(v[0],v[1],v[2],v[3],v[4],v[5]);'Q'->path.quadTo(v[0],v[1],v[2],v[3]);'Z'->path.close()}};path.fillType=if(props.string("fillRule")=="evenodd")Path.FillType.EVEN_ODD else Path.FillType.WINDING;invalidate()}
    override fun onMeasure(w:Int,h:Int){setMeasuredDimension(resolveSize(dp(24f),w),resolveSize(dp(24f),h))}
    override fun onDraw(canvas:Canvas) {
        val box=(props["viewBox"] as? JsonArray)?.map {it.jsonPrimitive.double}?:listOf(0.0,0.0,24.0,24.0)
        val scale=min(width/box[2],height/box[3]).toFloat();canvas.save();canvas.clipRect(0,0,width,height);canvas.translate((width-box[2].toFloat()*scale)/2,(height-box[3].toFloat()*scale)/2);canvas.scale(scale,scale);canvas.translate(-box[0].toFloat(),-box[1].toFloat())
        paint.color=color;paint.strokeWidth=props.number("strokeWidth",2.0).toFloat();paint.strokeCap=when(props.string("lineCap")){"butt"->Paint.Cap.BUTT;"square"->Paint.Cap.SQUARE;else->Paint.Cap.ROUND};paint.strokeJoin=when(props.string("lineJoin")){"miter"->Paint.Join.MITER;"bevel"->Paint.Join.BEVEL;else->Paint.Join.ROUND}
        if(props.string("fill")=="currentColor"){paint.style=Paint.Style.FILL;canvas.drawPath(path,paint)}
        if(props.string("stroke")!="none"){paint.style=Paint.Style.STROKE;canvas.drawPath(path,paint)};canvas.restore()
    }
}
internal class EqualGrid(context:Context):ViewGroup(context) {
    var columns=1;var gap=0
    override fun generateDefaultLayoutParams()=LayoutParams(-1,-2)
    override fun onMeasure(w:Int,h:Int){com.relo_ui.views.layout.SharedFrames.measureChildren(this)?.let {setMeasuredDimension(it.width(),it.height());return};val width=MeasureSpec.getSize(w);val cell=max(0,(width-paddingLeft-paddingRight-gap*(columns-1))/columns);val rows=mutableListOf<Int>();var index=0
        for(i in 0 until childCount){val child=getChildAt(i);if(child.visibility==GONE)continue;child.measure(MeasureSpec.makeMeasureSpec(cell,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED));val row=index++/columns;if(row==rows.size)rows+=0;rows[row]=max(rows[row],child.measuredHeight)}
        setMeasuredDimension(resolveSize(width,w),resolveSize(rows.sum()+max(0,rows.size-1)*gap+paddingTop+paddingBottom,h))}
    override fun onLayout(changed:Boolean,l:Int,t:Int,r:Int,b:Int){if(com.relo_ui.views.layout.SharedFrames.layoutChildren(this))return;val children=(0 until childCount).map {getChildAt(it)}.filter {it.visibility!=GONE};var y=paddingTop;for(row in children.chunked(columns)){val height=row.maxOf {it.measuredHeight};row.forEachIndexed {index,child->val col=if(layoutDirection==LAYOUT_DIRECTION_RTL)columns-index-1 else index;val x=paddingLeft+col*(child.measuredWidth+gap);child.layout(x,y,x+child.measuredWidth,y+height)};y+=height+gap}}
}
internal class SplitView(context:Context):ViewGroup(context) {
    var props=JsonObject(emptyMap());var change:((Double)->Unit)?=null;private var start=0f;private var initial=50.0
    override fun generateDefaultLayoutParams()=LayoutParams(-1,-1)
    private val vertical get()=props.string("orientation")=="vertical"
    override fun onMeasure(w:Int,h:Int){com.relo_ui.views.layout.SharedFrames.measureChildren(this)?.let {setMeasuredDimension(it.width(),it.height());return};val width=MeasureSpec.getSize(w);val height=if(MeasureSpec.getMode(h)==MeasureSpec.UNSPECIFIED)dp(256f)else MeasureSpec.getSize(h);val handle=dp(44f);val total=max(0,(if(vertical)height else width)-handle);val first=(total*props.number("value",50.0)/100).roundToInt();for(i in 0 until childCount){val size=when(i){0->first;1->handle;else->total-first};getChildAt(i).measure(MeasureSpec.makeMeasureSpec(if(vertical)width else size,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(if(vertical)size else height,MeasureSpec.EXACTLY))};setMeasuredDimension(resolveSize(width,w),resolveSize(height,h))}
    override fun onLayout(c:Boolean,l:Int,t:Int,r:Int,b:Int){if(!com.relo_ui.views.layout.SharedFrames.layoutChildren(this)){var offset=0;for(i in 0 until childCount){val child=getChildAt(i);val size=if(vertical)child.measuredHeight else child.measuredWidth;val origin=if(!vertical&&layoutDirection==LAYOUT_DIRECTION_RTL)width-offset-size else offset;child.layout(if(vertical)0 else origin,if(vertical)origin else 0,if(vertical)width else origin+size,if(vertical)origin+size else height);offset+=size}};if(childCount>1){val handle=getChildAt(1);handle.isFocusable=true;handle.contentDescription=props.string("label");handle.setOnTouchListener {_,event->when(event.actionMasked){MotionEvent.ACTION_DOWN->{start=if(vertical)event.rawY else event.rawX;initial=props.number("value",50.0);parent?.requestDisallowInterceptTouchEvent(true)};MotionEvent.ACTION_MOVE->{val delta=(if(vertical)event.rawY else event.rawX)-start;val total=max(1,(if(vertical)height else width)-dp(44f));val sign=if(!vertical&&layoutDirection==LAYOUT_DIRECTION_RTL)-1 else 1;change?.invoke((initial+sign*delta/total*100).coerceIn(props.number("min",10.0),props.number("max",90.0)))};MotionEvent.ACTION_UP,MotionEvent.ACTION_CANCEL->parent?.requestDisallowInterceptTouchEvent(false)};true};handle.setOnKeyListener {_,key,event->if(event.action==KeyEvent.ACTION_DOWN&&key in setOf(KeyEvent.KEYCODE_DPAD_LEFT,KeyEvent.KEYCODE_DPAD_RIGHT,KeyEvent.KEYCODE_DPAD_UP,KeyEvent.KEYCODE_DPAD_DOWN)){val sign=if(key in setOf(KeyEvent.KEYCODE_DPAD_LEFT,KeyEvent.KEYCODE_DPAD_UP))-1 else 1;change?.invoke((props.number("value",50.0)+sign).coerceIn(props.number("min",10.0),props.number("max",90.0)));true}else false}}}
}
internal class RangeView(context:Context):FrameLayout(context) {
    var tracking=false
    fun present(value:Double,second:Double?=null){if(tracking)return;val low=current.number("min");val high=current.number("max",100.0);bars.first().progress=((value-low)/(high-low)*10000).roundToInt().coerceIn(0,10000);if(second!=null)bars.last().progress=((second-low)/(high-low)*10000).roundToInt().coerceIn(0,10000)}
    private val bars=listOf(SeekBar(context),SeekBar(context));private var current=JsonObject(emptyMap());var change:((JsonElement)->Unit)?=null;private var selected=0
    init {bars.forEach {addView(it,LayoutParams(-1,dp(44f)));it.max=10000};minimumHeight=dp(44f)}
    fun update(props:JsonObject) {current=props;val value=props["value"];val numbers=(value as? JsonArray)?.map {it.jsonPrimitive.double}?:listOf((value as? JsonPrimitive)?.doubleOrNull?:0.0);val min=props.number("min");val max=props.number("max",100.0)
        bars.forEachIndexed {index,bar->bar.setOnSeekBarChangeListener(null);bar.visibility=if(index<numbers.size)VISIBLE else GONE;bar.isEnabled=props.flag("enabled",true);bar.contentDescription=props.string("label")+if(numbers.size==2)if(index==0)" minimum"else" maximum"else"";bar.accessibilityDelegate=object:View.AccessibilityDelegate(){override fun onInitializeAccessibilityNodeInfo(host:View,info:android.view.accessibility.AccessibilityNodeInfo){super.onInitializeAccessibilityNodeInfo(host,info);info.rangeInfo=android.view.accessibility.AccessibilityNodeInfo.RangeInfo.obtain(android.view.accessibility.AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_FLOAT,min.toFloat(),max.toFloat(),(numbers.getOrNull(index)?:min).toFloat())};override fun performAccessibilityAction(host:View,action:Int,args:android.os.Bundle?):Boolean {if(action==android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_FORWARD||action==android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD){val next=numbers.toMutableList();var value=((numbers.getOrNull(index)?:min)+props.number("step",1.0)*(if(action==android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)1 else -1)).coerceIn(min,max);if(numbers.size==2)value=if(index==0)min(value,numbers[1])else max(value,numbers[0]);next[index]=value;change?.invoke(if(numbers.size==1)JsonPrimitive(value)else JsonArray(next.map(::JsonPrimitive)));return true};return super.performAccessibilityAction(host,action,args)}};bar.keyProgressIncrement=max(1,(props.number("step",1.0)/(max-min)*10000).roundToInt());bar.progress=if(index<numbers.size)((numbers[index]-min)/(max-min)*10000).roundToInt()else 0;bar.setOnSeekBarChangeListener(object:SeekBar.OnSeekBarChangeListener {override fun onStartTrackingTouch(b:SeekBar){tracking=true};override fun onStopTrackingTouch(b:SeekBar){tracking=false};override fun onProgressChanged(b:SeekBar,p:Int,user:Boolean){if(!user)return;val step=props.number("step",1.0);var n=(min+round((p/10000.0*(max-min))/step)*step).coerceIn(min,max);if(numbers.size==2)n=if(index==0)min(n,numbers[1])else max(n,numbers[0]);val next=numbers.toMutableList();next[index]=n;change?.invoke(if(numbers.size==1)JsonPrimitive(n)else JsonArray(next.map(::JsonPrimitive)))}})}
    }
    override fun dispatchTouchEvent(event:MotionEvent):Boolean {if(event.actionMasked==MotionEvent.ACTION_DOWN){val ratio=(event.x-paddingLeft).coerceIn(0f,max(1,width-paddingLeft-paddingRight).toFloat())/max(1,width-paddingLeft-paddingRight);selected=if(bars[1].visibility==VISIBLE&&abs(bars[1].progress/10000f-ratio)<abs(bars[0].progress/10000f-ratio))1 else 0};return bars[selected].dispatchTouchEvent(event)}
}
internal class PopupHost(context:Context):FrameLayout(context) {
    fun presentBackdrop(alpha:Float){dialog?.window?.setDimAmount(.1f*alpha)}
    fun finishMotion(){if(!props.flag("value"))dialog?.hide()}
    val childrenHost=object:PresentationHostFrame(context){override fun dispatchTouchEvent(event:MotionEvent):Boolean=if(!props.flag("value"))true else super.dispatchTouchEvent(event)};private val scroll=ScrollView(context);private var dialog:Dialog?=null;private var returnFocus:View?=null
    var props=JsonObject(emptyMap());var anchor:View?=null;var requestClose:(()->Unit)?=null;var requestDetent:((Int)->Unit)?=null;private var dragStart=0f;private var dragHeight=0
    init {scroll.addView(childrenHost,LayoutParams(-1,-2));importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_NO
        scroll.setOnTouchListener {_,event->
            if(props.string("mode")!="edge"||props.string("side","bottom") !in setOf("top","bottom")||scroll.scrollY>0)return@setOnTouchListener false
            val detents=(props["detents"] as? JsonArray)?.map {it.jsonPrimitive.double}?:emptyList();val index=props.number("detent").toInt();val sign=if(props.string("side","bottom")=="bottom")1 else -1
            when(event.actionMasked){MotionEvent.ACTION_DOWN->{dragStart=event.rawY;dragHeight=dialog?.window?.decorView?.height?:0};MotionEvent.ACTION_UP->{val distance=sign*(event.rawY-dragStart);if(index==0&&props.flag("dismissible",true)&&distance>dp(80f))requestClose?.invoke()else if(detents.isNotEmpty()&&abs(distance)>dp(24f)){val target=(index+if(distance<0)1 else -1).coerceIn(0,detents.lastIndex);if(target!=index)requestDetent?.invoke(target)};update(props)}};false
        }
    }
    override fun onMeasure(w:Int,h:Int){setMeasuredDimension(0,0)}
    fun update(value:JsonObject){props=value;if(!value.flag("value")){val motion=getTag(R.id.relo_motion_presentation) as? MotionPresentation;childrenHost.isEnabled=false;childrenHost.importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS;returnFocus?.requestFocus();if(motion?.plan?.exit?.isNotEmpty()!=true)dialog?.hide();return};childrenHost.isEnabled=true;childrenHost.importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_AUTO;if(!isAttachedToWindow)return;showSurface()}
    private fun showSurface(){val mode=props.string("mode","modal");val notification=mode=="notification"
        if(dialog==null){returnFocus=rootView.findFocus();dialog=Dialog(context).apply {setContentView(scroll);setOnCancelListener {requestClose?.invoke()};setOnKeyListener {_,key,event->if(key==KeyEvent.KEYCODE_ESCAPE&&event.action==KeyEvent.ACTION_DOWN&&props.flag("dismissible",true)){requestClose?.invoke();true}else false}}}
        val surface=dialog!!;surface.setCancelable(props.flag("dismissible",true));surface.setCanceledOnTouchOutside(props.flag("dismissible",true));surface.show();val window=surface.window?:return;window.setBackgroundDrawableResource(android.R.color.transparent);window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        window.setDimAmount(if(mode=="anchored"||notification)0f else .1f);if(mode=="anchored"||notification)window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)else window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        if(notification)window.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)else window.clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
        val metrics=context.resources.displayMetrics;val side=props.string("side","bottom");var width=min(dp(if(mode=="anchored")320f else 512f),metrics.widthPixels-dp(32f));var height=WindowManager.LayoutParams.WRAP_CONTENT;var gravity=Gravity.CENTER
        if(mode=="edge"||notification){gravity=when(side){"top"->Gravity.TOP or Gravity.CENTER_HORIZONTAL;"left"->Gravity.LEFT;"right"->Gravity.RIGHT;else->Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL};if(side in setOf("left","right")){width=min(dp(320f),(metrics.widthPixels*.85).toInt());height=WindowManager.LayoutParams.MATCH_PARENT}}
        val detents=(props["detents"] as? JsonArray)?.map {it.jsonPrimitive.double}?:emptyList();val index=props.number("detent").toInt();if(mode=="edge"&&detents.indices.contains(index))height=(metrics.heightPixels*detents[index]).toInt()
        if(mode=="anchored"&&anchor?.isAttachedToWindow==true){val xy=IntArray(2);anchor!!.getLocationOnScreen(xy);gravity=Gravity.TOP or Gravity.LEFT;val attr=window.attributes;attr.x=xy[0].coerceIn(dp(8f),max(dp(8f),metrics.widthPixels-width-dp(8f)));childrenHost.measure(MeasureSpec.makeMeasureSpec(width,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(metrics.heightPixels-dp(32f),MeasureSpec.AT_MOST));val below=xy[1]+anchor!!.height+dp(8f);attr.y=if(below+childrenHost.measuredHeight>metrics.heightPixels)max(dp(8f),xy[1]-childrenHost.measuredHeight-dp(8f))else below;window.attributes=attr}
        window.setGravity(gravity);window.setLayout(width,height)
    }
    override fun onAttachedToWindow(){super.onAttachedToWindow();if(props.flag("value"))post {showSurface()}}
    override fun onDetachedFromWindow(){dialog?.hide();super.onDetachedFromWindow()}
    fun release(){childrenHost.measureShared=null;childrenHost.layoutShared=null;dialog?.setOnCancelListener(null);dialog?.setOnKeyListener(null);dialog?.dismiss();dialog=null;requestClose=null;requestDetent=null;returnFocus=null;childrenHost.removeAllViews()}
}
internal class FollowScrollView(context:Context):ScrollView(context) {
    override fun dispatchDraw(canvas:Canvas) = drawViewport(canvas) { super.dispatchDraw(canvas) }
    var preparingTextLayout=false
    var follow=false;var onScroll:((Double,Boolean,Double,Double)->Unit)?=null
    private var lastMetrics:List<Double> = emptyList()
    private fun reportMetrics(){if(preparingTextLayout)return;val density=resources.displayMetrics.density.toDouble();val content=max(1,getChildAt(0)?.height?:0)/density;val viewport=height/density;if(viewport<=0)return;val offset=(scrollY/density).coerceIn(0.0,max(0.0,content-viewport));val next=listOf(offset,content,viewport);if(next==lastMetrics)return;lastMetrics=next;post {onScroll?.invoke(offset,offset>=max(0.0,content-viewport)-2,content,viewport)}}
    private var wasAtEnd=true;private var anchor:View?=null;private var offset=0
    fun capture(){wasAtEnd=scrollY>=max(0,(getChildAt(0)?.height?:0)-height)-dp(2f);val body=getChildAt(0) as? ViewGroup;anchor=body?.let {(0 until it.childCount).map(it::getChildAt).firstOrNull {v->v.bottom>scrollY}};offset=(anchor?.top?:0)-scrollY}
    override fun onLayout(c:Boolean,l:Int,t:Int,r:Int,b:Int){super.onLayout(c,l,t,r,b);if(preparingTextLayout)return;if(follow&&wasAtEnd)scrollTo(0,max(0,(getChildAt(0)?.height?:0)-height))else anchor?.takeIf {it.parent!=null}?.let {scrollTo(0,it.top-offset)};anchor=null;wasAtEnd=scrollY>=max(0,(getChildAt(0)?.height?:0)-height)-dp(2f);reportMetrics()}
    override fun onScrollChanged(l:Int,t:Int,oldl:Int,oldt:Int){super.onScrollChanged(l,t,oldl,oldt);if(preparingTextLayout)return;val end=t>=max(0,(getChildAt(0)?.height?:0)-height)-dp(2f);wasAtEnd=end;reportMetrics()}
}

/** Controlled geometry only; never attaches a platform scrollbar to another view. */
internal class ScrollbarView(context: Context) : View(context) {
    var dragging=false
    fun present(next:Double){if(!dragging){value=next;invalidate()}}
    var change: ((Double) -> Unit)? = null
    var color = Color.GRAY
    private var value = 0.0
    private var logicalValue=0.0
    private var fraction = 1.0
    private var horizontal = false
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var initial = 0.0
    private var start = 0f
    fun update(props: JsonObject) {
        value = props.number("value");logicalValue=value; fraction = props.number("thumbFraction", 1.0)
        horizontal = props.string("axis") == "horizontal"
        isEnabled = props.flag("enabled", true); isFocusable = isEnabled
        contentDescription = props.string("label"); invalidate()
    }
    override fun onDraw(canvas: Canvas) {
        val extent = if (horizontal) width.toFloat() else height.toFloat()
        val thumb = max(dp(16f).toFloat(), (extent * fraction).toFloat()).coerceAtMost(extent)
        val origin = ((extent - thumb) * value).toFloat()
        paint.color = color
        val rect = if (horizontal) RectF(origin, max(0f, height - dp(4f).toFloat()), origin + thumb, height.toFloat())
            else RectF(max(0f, width - dp(4f).toFloat()), origin, width.toFloat(), origin + thumb)
        canvas.drawRoundRect(rect, dp(2f).toFloat(), dp(2f).toFloat(), paint)
    }
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!isEnabled) return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> { dragging=true; start = if(horizontal) event.x else event.y; initial = value; parent?.requestDisallowInterceptTouchEvent(true) }
            MotionEvent.ACTION_MOVE -> { val extent = if(horizontal) width else height; val thumb = max(dp(16f).toDouble(), extent * fraction); val delta = (if(horizontal) event.x else event.y) - start; change?.invoke((initial + delta / max(1.0, extent - thumb)).coerceIn(0.0, 1.0)) }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {dragging=false;parent?.requestDisallowInterceptTouchEvent(false);performClick()}
        }; return true
    }
    override fun performClick(): Boolean { super.performClick(); return true }
    override fun onInitializeAccessibilityNodeInfo(info: android.view.accessibility.AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info); info.className = "android.widget.SeekBar"
        info.rangeInfo = android.view.accessibility.AccessibilityNodeInfo.RangeInfo.obtain(android.view.accessibility.AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_FLOAT, 0f, 1f, logicalValue.toFloat())
        if(isEnabled){info.addAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_FORWARD);info.addAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)}
    }
    override fun performAccessibilityAction(action: Int, arguments: android.os.Bundle?): Boolean {
        if(isEnabled && action in setOf(4096,8192)){change?.invoke((logicalValue + if(action==4096).1 else -.1).coerceIn(0.0,1.0));return true}
        return super.performAccessibilityAction(action, arguments)
    }
}

internal class GestureView(context: Context) : FrameLayout(context) {
    var gesture: ((String,Double,Double)->Unit)? = null
    private var kind = "longPress"
    private var duration = 500L
    private var startX = 0f; private var startY = 0f; private var active = false
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    private val timeout = Runnable { active = true; gesture?.invoke("began",0.0,0.0) }
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    fun update(props: JsonObject) { kind=props.string("kind","longPress"); duration=(props.number("duration",.5)*1000).toLong();isEnabled=props.flag("enabled",true) }
    override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
        if(!isEnabled)return false
        when(event.actionMasked){
            MotionEvent.ACTION_DOWN -> {handler.removeCallbacks(timeout);startX=event.x;startY=event.y;active=false;if(kind=="longPress")handler.postDelayed(timeout,duration)}
            MotionEvent.ACTION_MOVE -> {if(abs(event.x-startX)>slop||abs(event.y-startY)>slop){handler.removeCallbacks(timeout);if(kind=="drag"&&!active){active=true;gesture?.invoke("began",0.0,0.0);parent?.requestDisallowInterceptTouchEvent(true)}}}
            MotionEvent.ACTION_UP,MotionEvent.ACTION_CANCEL -> handler.removeCallbacks(timeout)
        };return active
    }
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if(!active)return super.onTouchEvent(event)
        val density=resources.displayMetrics.density.toDouble()
        when(event.actionMasked){
            MotionEvent.ACTION_MOVE -> if(kind=="drag")gesture?.invoke("changed",(event.x-startX)/density,(event.y-startY)/density)
            MotionEvent.ACTION_UP,MotionEvent.ACTION_CANCEL -> {gesture?.invoke(if(event.actionMasked==MotionEvent.ACTION_UP)"ended"else"cancelled",(event.x-startX)/density,(event.y-startY)/density);active=false;parent?.requestDisallowInterceptTouchEvent(false)}
        };return true
    }
    override fun onDetachedFromWindow(){handler.removeCallbacks(timeout);active=false;super.onDetachedFromWindow()}
}
