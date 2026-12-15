package app.ridegether.ridegether_v2.auto

import org.junit.Assert.assertEquals
import org.junit.Test

class RideGetherMessageHistoryTest {
    private val first = RideGetherCarMessage("1", "Rider", "Hello")
    private val sent = RideGetherCarMessage("2", "Me", "On my way")

    @Test
    fun `sync refreshes observers with the latest history without replaying identical updates`() {
        val history = RideGetherMessageHistory()
        val observed = mutableListOf<List<RideGetherCarMessage>>()
        history.addObserver { observed.add(history.snapshot()) }

        history.replace(listOf(first))
        history.replace(listOf(first, sent))
        history.replace(listOf(first, sent))
        history.replace(emptyList())

        assertEquals(listOf(listOf(first), listOf(first, sent), emptyList<RideGetherCarMessage>()), observed)
    }

    @Test
    fun `stopped screen receives latest snapshot when it starts again`() {
        val history = RideGetherMessageHistory()
        val observed = mutableListOf<List<RideGetherCarMessage>>()
        val refresh = RideGetherMessageHistoryRefresh(history) { observed.add(history.snapshot()) }
        history.replace(listOf(first))
        refresh.start()
        refresh.stop()

        history.replace(listOf(first, sent))

        assertEquals(listOf(listOf(first)), observed)
        refresh.start()
        assertEquals(listOf(listOf(first), listOf(first, sent)), observed)
        history.replace(listOf(sent))
        assertEquals(listOf(sent), observed.last())
        refresh.stop()
        refresh.stop()
        history.replace(emptyList())
        assertEquals(3, observed.size)
    }

    @Test
    fun `history snapshots are isolated from mutable input and output`() {
        val history = RideGetherMessageHistory()
        val input = mutableListOf(first)
        history.replace(input)
        input.add(sent)
        val snapshot = history.snapshot().toMutableList()
        snapshot.clear()

        assertEquals(listOf(first), history.snapshot())
    }
}