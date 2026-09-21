package com.relo_ui.examples.navigation

import android.app.AlertDialog
import android.app.Dialog
import android.os.Bundle
import androidx.fragment.app.DialogFragment
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import com.relo_ui.examples.ExamplesModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Native host destinations remain ordinary Android UI, including restorable dialogs. */
class HostDialogFragment : DialogFragment() {
    override fun onCreateDialog(savedInstanceState: Bundle?): Dialog {
        val route = requireArguments().getString("route")!!
        val payload = requireArguments().getString("payload")!!
        val message =
            when (route) {
                "privacy" ->
                    "This local demo stores data only in the Python process. No analytics or external AI provider is used."
                "hotelRooms" -> "Demo booking handoff. No reservation or payment is made.\n$payload"
                "tripSearch" ->
                    "Dates and guests are host-owned. This demo uses the October Lisbon trip."
                "filters" -> "Open Hotel search to try live filtering."
                "profile" -> "Demo profile\n$payload"
                "comments" -> "Maya: Thanks for sharing!\nLeo: Looks wonderful."
                "cart" -> "Loading cart…"
                else -> payload
            }
        val title = if (route == "cart") "Demo cart" else route.replaceFirstChar { it.uppercase() }
        val dialog =
            AlertDialog.Builder(requireContext())
                .setTitle(title)
                .setMessage(message)
                .setPositiveButton("Done", null)
                .create()

        if (route == "cart") {
            val repository =
                ViewModelProvider(requireActivity())[ExamplesModel::class.java].repository
            lifecycleScope.launch {
                try {
                    val cart =
                        repository.get("/api/host-state").jsonObject.getValue("cart").jsonArray
                    val summary =
                        if (cart.isEmpty()) "Your cart is empty."
                        else
                            cart.joinToString("\n") {
                                val item = it.jsonObject
                                "${item["quantity"]} × ${item["variantId"]?.jsonPrimitive?.content}"
                            }
                    dialog.setMessage(summary)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    dialog.setMessage(error.message ?: "Cart unavailable")
                }
            }
        }
        return dialog
    }

    companion object {
        fun create(route: String, payload: JsonElement) =
            HostDialogFragment().apply {
                arguments =
                    Bundle().apply {
                        putString("route", route)
                        putString("payload", payload.toString())
                    }
            }
    }
}
