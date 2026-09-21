package com.relo_ui.examples

import android.content.res.Configuration
import android.os.Bundle
import android.view.ContextThemeWrapper
import androidx.fragment.app.FragmentActivity
import com.relo_ui.views.RemoteView

class TestHostActivity : FragmentActivity() {
    lateinit var remote: RemoteView

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val configuration = Configuration(resources.configuration)
        configuration.fontScale = intent.getFloatExtra("testFontScale", configuration.fontScale)
        if (intent.getBooleanExtra("testNight", false)) {
            configuration.uiMode =
                (configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or
                    Configuration.UI_MODE_NIGHT_YES
        }
        val surfaceContext =
            if (intent.hasExtra("testFontScale") || intent.hasExtra("testNight")) {
                ContextThemeWrapper(createConfigurationContext(configuration), R.style.AppTheme)
            } else this
        remote = RemoteView(surfaceContext)
        setContentView(remote)
        if (intent.hasExtra("testFontScale") || intent.hasExtra("testNight")) {
            if (intent.getBooleanExtra("testNight", false)) {
                window.decorView.systemUiVisibility =
                    window.decorView.systemUiVisibility and
                        android.view.View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR.inv()
            }
            androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(remote) { view, insets ->
                val bars = insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars())
                view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                insets
            }
            androidx.core.view.ViewCompat.requestApplyInsets(remote)
        }
    }
}
