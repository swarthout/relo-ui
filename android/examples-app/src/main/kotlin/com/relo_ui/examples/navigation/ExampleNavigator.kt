package com.relo_ui.examples.navigation

import android.os.Bundle
import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentManager
import com.relo_ui.examples.MainActivity
import com.relo_ui.examples.R
import com.relo_ui.examples.screens.chat.ChatFragment
import com.relo_ui.examples.screens.details.HotelDetailsFragment
import com.relo_ui.examples.screens.documentation.DocumentationFragment
import com.relo_ui.examples.screens.explore.ExploreFragment
import com.relo_ui.examples.screens.feed.FeedFragment
import com.relo_ui.examples.screens.gallery.GalleryFragment
import com.relo_ui.examples.screens.hotels.HotelsFragment
import com.relo_ui.examples.screens.map.MapFragment
import com.relo_ui.examples.screens.settings.SettingsFragment
import com.relo_ui.examples.screens.shop.ShopFragment
import com.relo_ui.examples.ui.ScreenEvent
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Explicit app routes. Relo asks the host to navigate; it does not own the back stack. */
class ExampleNavigator(private val activity: MainActivity) {
    private val fragments
        get() = activity.supportFragmentManager

    fun start() {
        fragments
            .beginTransaction()
            .setReorderingAllowed(true)
            .replace(R.id.screen_container, GalleryFragment(), "gallery")
            .commitNow()
    }

    fun openExample(id: String, resourceId: String? = null) {
        val screen: Fragment =
            when (id) {
                "settings" -> SettingsFragment()
                "map" -> MapFragment()
                "social-feed" -> FeedFragment()
                "ecommerce" -> ShopFragment()
                "travel-hotels" -> HotelsFragment()
                "ai-chat" -> ChatFragment()
                "shared-explore" -> ExploreFragment()
                "shared-hotel-details" -> HotelDetailsFragment()
                "components-fieldtrip", "components-sidequest" -> DocumentationFragment.create(id)
                else -> error("Unknown example: $id")
            }
        if (resourceId != null) {
            screen.arguments = Bundle().apply { putString("resourceId", resourceId) }
        }
        fragments
            .beginTransaction()
            .setReorderingAllowed(true)
            .replace(R.id.screen_container, screen, id)
            .addToBackStack(id)
            .commit()
    }

    fun showGallery() {
        fragments.popBackStackImmediate(null, FragmentManager.POP_BACK_STACK_INCLUSIVE)
    }

    fun navigate(event: ScreenEvent.Navigate) {
        when (event.route) {
            "hotel" ->
                openExample(
                    "shared-hotel-details",
                    event.payload.jsonObject.getValue("id").jsonPrimitive.content,
                )
            "product" ->
                openExample(
                    "ecommerce",
                    event.payload.jsonObject.getValue("id").jsonPrimitive.content,
                )
            else ->
                HostDialogFragment.create(event.route, event.payload).show(fragments, "host-dialog")
        }
    }
}
