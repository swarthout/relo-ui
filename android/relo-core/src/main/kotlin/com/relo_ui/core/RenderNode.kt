package com.relo_ui.core

import kotlinx.serialization.json.*

/** Immutable, evaluated native node. No Android objects are stored in a logical session. */
data class RenderNode(val id:String,val type:String,val props:JsonObject,val decoded:Any?,val classes:String,val shown:Boolean,val children:List<RenderNode>,val ref:String?=null,val theme:DocumentTheme=DocumentTheme(),val presentationAnchor:String?=null,val labelTarget:String?=null,val revision:Long=0)
