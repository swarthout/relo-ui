package com.relo_ui.examples.screens.documentation

import android.os.Bundle
import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.ui.ReloScreenFragment
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.serialization.json.JsonElement

/** Original shared examples with document-owned interactions and simulated output. */
class DocumentationFragment : ReloScreenFragment() {
    private val documentId get() = requireArguments().getString("documentId")!!
    override val screenTitle get() = if (documentId == "components-fieldtrip") "Fieldtrip" else "Sidequest"

    override fun createScreenModel(dependencies: ExamplesModel) =
        DocumentationViewModel(documentId, dependencies.repository)

    companion object {
        fun create(documentId: String) = DocumentationFragment().apply {
            arguments = Bundle().apply { putString("documentId", documentId) }
        }
    }
}

class DocumentationViewModel(documentId: String, repository: DemoRepository) :
    ScreenViewModel(documentId, repository) {
    override fun onOutput(name: String, payload: JsonElement) {
        if (name == "tripPlanned") showMessage("Added to your demo itinerary. No reservation was made.")
        if (name == "demoCheckout") showMessage("Demo checkout complete. Nothing was charged.")
    }
}
