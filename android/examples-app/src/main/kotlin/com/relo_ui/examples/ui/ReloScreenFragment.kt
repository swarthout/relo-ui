package com.relo_ui.examples.ui

import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.fragment.app.Fragment
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.MainActivity
import com.relo_ui.views.RemoteSizing
import com.relo_ui.views.RemoteView
import kotlinx.coroutines.launch

/** Shared attachment/loading mechanics. Feature Fragments supply their own binding model. */
abstract class ReloScreenFragment : Fragment() {
    abstract val screenTitle: String
    protected open val sizing = RemoteSizing.Viewport

    protected abstract fun createScreenModel(dependencies: ExamplesModel): ScreenViewModel

    lateinit var screenModel: ScreenViewModel
        private set

    private var content: FrameLayout? = null
    private var remoteView: RemoteView? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val dependencies = ViewModelProvider(requireActivity())[ExamplesModel::class.java]
        val factory =
            object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T {
                    return createScreenModel(dependencies) as T
                }
            }
        // The owner is this Fragment, not the Activity or its short-lived View.
        screenModel = ViewModelProvider(this, factory)[ScreenViewModel::class.java]
        screenModel.load()
    }

    override fun onCreateView(inflater: LayoutInflater, parent: ViewGroup?, state: Bundle?): View {
        return FrameLayout(requireContext()).also { content = it }
    }

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                screenModel.state.collect(::render)
            }
        }
        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                screenModel.events.collect { event ->
                    when (event) {
                        is ScreenEvent.Navigate ->
                            (requireActivity() as MainActivity).navigate(event)
                        is ScreenEvent.Message ->
                            Toast.makeText(context, event.text, Toast.LENGTH_LONG).show()
                        ScreenEvent.Dismiss ->
                            requireActivity().onBackPressedDispatcher.onBackPressed()
                    }
                }
            }
        }
    }

    private fun render(state: ScreenState) {
        val container = content ?: return
        if (state is ScreenState.Ready && remoteView != null) return
        remoteView?.detach()
        remoteView = null
        container.removeAllViews()
        when (state) {
            ScreenState.Loading -> container.addView(ProgressBar(requireContext()))
            is ScreenState.Failed -> {
                val error =
                    LinearLayout(requireContext()).apply {
                        orientation = LinearLayout.VERTICAL
                        setPadding(32, 32, 32, 32)
                        addView(
                            TextView(context).apply {
                                text = "Unable to open example\n${state.message}"
                            }
                        )
                        addView(
                            Button(context).apply {
                                text = "Retry"
                                setOnClickListener { screenModel.load() }
                            }
                        )
                    }
                container.addView(error)
            }
            is ScreenState.Ready -> {
                val surface = RemoteView(requireContext())
                remoteView = surface
                if (sizing == RemoteSizing.Content) {
                    val scroll = ScrollView(requireContext())
                    scroll.addView(surface, ViewGroup.LayoutParams(-1, -2))
                    container.addView(scroll, ViewGroup.LayoutParams(-1, -1))
                } else {
                    container.addView(surface, ViewGroup.LayoutParams(-1, -1))
                }
                surface.attach(state.session, viewLifecycleOwner, sizing)
            }
        }
    }

    override fun onDestroyView() {
        // Detach native Views, but keep the Fragment-owned logical session alive.
        remoteView?.detach()
        remoteView = null
        content = null
        super.onDestroyView()
    }
}
