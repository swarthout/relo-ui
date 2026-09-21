package com.relo_ui.examples.screens.gallery

import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.fragment.app.Fragment
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.MainActivity
import com.relo_ui.views.RemoteTheme
import kotlinx.coroutines.launch

class GalleryFragment : Fragment() {
    private lateinit var model: GalleryViewModel

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val dependencies = ViewModelProvider(requireActivity())[ExamplesModel::class.java]
        model =
            ViewModelProvider(
                this,
                object : ViewModelProvider.Factory {
                    @Suppress("UNCHECKED_CAST")
                    override fun <T : ViewModel> create(modelClass: Class<T>): T =
                        GalleryViewModel(dependencies.repository) as T
                },
            )[GalleryViewModel::class.java]
    }

    override fun onCreateView(inflater: LayoutInflater, parent: ViewGroup?, state: Bundle?): View =
        ScrollView(requireContext()).apply {
            addView(
                LinearLayout(context).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding(dp(24), dp(24), dp(24), dp(24))
                    setBackgroundColor(RemoteTheme().color(context, "background"))
                }
            )
        }

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        val list = (view as ScrollView).getChildAt(0) as LinearLayout
        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                model.state.collect { state -> render(list, state) }
            }
        }
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    private fun render(list: LinearLayout, state: GalleryState) {
        list.removeAllViews()
        val theme = RemoteTheme()
        fun heading(value: String, size: Float, token: String, bold: Boolean = false) =
            TextView(requireContext()).apply {
                text = value
                textSize = size
                setTextColor(theme.color(context, token))
                if (bold) typeface = Typeface.create("sans-serif", Typeface.BOLD)
                setPadding(0, 0, 0, dp(12))
            }
        list.addView(heading("RELO  /  THE NATIVE COLLECTION", 12f, "accent", true))
        list.addView(heading("Small details.\nBetter experiences.", 34f, "foreground", true))
        list.addView(
            heading(
                "Explore eight working experiences, from everyday essentials to your next escape.",
                16f,
                "muted-foreground",
            )
        )
        list.addView(heading("LIVE EXAMPLES", 12f, "muted-foreground", true))
        for ((index, example) in state.examples.withIndex()) {
            val card =
                LinearLayout(requireContext()).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding(dp(18), dp(8), dp(18), dp(18))
                    background =
                        GradientDrawable().apply {
                            setColor(theme.color(context, "card"))
                            cornerRadius = dp(12).toFloat()
                            setStroke(dp(1), theme.color(context, "border"))
                        }
                    layoutParams = LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(12) }
                }
            card.addView(
                Button(requireContext()).apply {
                    text = example.title
                    isAllCaps = false
                    textSize = 18f
                    typeface = Typeface.DEFAULT_BOLD
                    gravity = android.view.Gravity.START or android.view.Gravity.CENTER_VERTICAL
                    setTextColor(theme.color(context, "foreground"))
                    background =
                        android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT)
                    stateListAnimator = null
                    setPadding(0, 0, 0, 0)
                    minimumHeight = dp(48)
                    setOnClickListener {
                        (requireActivity() as MainActivity).openExample(example.id)
                    }
                },
                LinearLayout.LayoutParams(-1, -2),
            )
            card.addView(heading(example.description, 14f, "muted-foreground"))
            card.addView(heading("0${index + 1}     EXPLORE  →", 11f, "accent", true))
            list.addView(card)
        }
        state.error?.let { message ->
            list.addView(heading(message, 14f, "danger"))
            list.addView(
                Button(requireContext()).apply {
                    text = "Retry connection"
                    setOnClickListener { model.load() }
                }
            )
        }
    }
}
