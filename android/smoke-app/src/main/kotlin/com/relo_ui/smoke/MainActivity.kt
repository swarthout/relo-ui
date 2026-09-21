package com.relo_ui.smoke

import android.os.Bundle
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView

/** Toolchain probe only. No Relo runtime or proposed public APIs are implemented. */
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                var count by rememberSaveable { mutableIntStateOf(0) }
                Surface(Modifier.fillMaxSize()) {
                    Column(
                        Modifier.padding(horizontal = 24.dp, vertical = 64.dp),
                        verticalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        Text("Relo Android", style = MaterialTheme.typography.headlineLarge)
                        Text("Development environment ready")
                        Text("Compose host + native Android View")
                        AndroidView(
                            factory = { context -> TextView(context).apply { textSize = 20f } },
                            update = { view ->
                                view.text = "Native View count: $count"
                                view.contentDescription = "Native View count: $count"
                            },
                        )
                        Button(onClick = { count++ }) { Text("Increment") }
                        Text("Count: $count")
                        Text("Toolchain smoke app — Relo implementation comes next.")
                    }
                }
            }
        }
    }
}
