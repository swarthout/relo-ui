package com.relo_ui.core

import kotlinx.serialization.json.JsonNull
import org.junit.Assert.*
import org.junit.Test

class AttachmentLifecycleTest {
    @Test
    fun closeReleasesThePresentationOnceAfterClosingTheLogicalSession() {
        val session = ReloRuntime().session(RemoteDocument("<Text text='Image owner'/>"))
        var releases = 0
        session.attach(
            Any(),
            render = {},
            command = { _, _, _ -> JsonNull },
            onClose = {
                assertTrue(session.isClosed)
                releases++
            },
        )
        session.close()
        session.close()
        assertEquals(1, releases)
    }

    @Test
    fun detachingDropsTheOldPresentationCallbackBeforeReattachment() {
        val session = ReloRuntime().session(RemoteDocument("<Text text='Retained session'/>"))
        val first = Any()
        var oldReleases = 0
        var newReleases = 0
        session.attach(
            first,
            render = {},
            command = { _, _, _ -> JsonNull },
            onClose = { oldReleases++ },
        )
        session.detach(first)
        session.attach(
            Any(),
            render = {},
            command = { _, _, _ -> JsonNull },
            onClose = { newReleases++ },
        )
        session.close()
        assertEquals(0, oldReleases)
        assertEquals(1, newReleases)
    }
}
