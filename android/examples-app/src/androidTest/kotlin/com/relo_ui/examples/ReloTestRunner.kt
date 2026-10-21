package com.relo_ui.examples

import android.os.Bundle
import androidx.test.runner.AndroidJUnitRunner

/** A host-only migration selector; document/server data cannot enable it. */
class ReloTestRunner : AndroidJUnitRunner() {
    override fun onCreate(arguments: Bundle?) {
        if (arguments?.getString("reloSharedLayout") == "1")
            System.setProperty("relo.shared.layout", "1")
        else System.clearProperty("relo.shared.layout")
        super.onCreate(arguments)
    }
}
