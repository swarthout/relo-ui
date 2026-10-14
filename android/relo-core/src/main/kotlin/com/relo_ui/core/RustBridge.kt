package com.relo_ui.core

import com.relo_ui.internal.rust.CoreException
internal inline fun <T> rustCall(block:()->T):T = try {block()} catch(e:CoreException.Failure) {throw ReloError(e.code,e.detail,e.location)}
