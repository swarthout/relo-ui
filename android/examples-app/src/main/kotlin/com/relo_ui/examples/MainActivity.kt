package com.relo_ui.examples

import android.os.Bundle
import android.widget.Button
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.ViewModelProvider
import com.relo_ui.examples.navigation.ExampleNavigator
import com.relo_ui.examples.ui.ReloScreenFragment
import com.relo_ui.examples.ui.ScreenEvent

/** The Activity owns the window and navigation chrome, not screen sessions or bindings. */
class MainActivity : FragmentActivity() {
    private lateinit var navigator: ExampleNavigator
    lateinit var model: ExamplesModel
        private set

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        val theme = com.relo_ui.views.RemoteTheme()
        findViewById<android.view.View>(R.id.activity_root)
            .setBackgroundColor(theme.color(this, "background"))
        findViewById<TextView>(R.id.screen_title).setTextColor(theme.color(this, "foreground"))
        findViewById<Button>(R.id.examples_button).apply {
            setTextColor(theme.color(context, "accent"))
            background = android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT)
            stateListAnimator = null
        }
        model = ViewModelProvider(this)[ExamplesModel::class.java]
        navigator = ExampleNavigator(this)

        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.activity_root)) { view, insets
            ->
            val padding = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            view.setPadding(padding.left, padding.top, padding.right, padding.bottom)
            insets
        }
        findViewById<Button>(R.id.examples_button).setOnClickListener { showGallery() }
        supportFragmentManager.addOnBackStackChangedListener(::updateTitle)

        // FragmentManager restores screens, arguments and the back stack after recreation.
        if (savedInstanceState == null) navigator.start()
        updateTitle()
    }

    fun openExample(id: String) = navigator.openExample(id)

    fun showGallery() = navigator.showGallery()

    fun navigate(event: ScreenEvent.Navigate) = navigator.navigate(event)

    private fun updateTitle() {
        val fragment = supportFragmentManager.findFragmentById(R.id.screen_container)
        findViewById<TextView>(R.id.screen_title).text =
            (fragment as? ReloScreenFragment)?.screenTitle ?: "Relo / Android"
    }
}
