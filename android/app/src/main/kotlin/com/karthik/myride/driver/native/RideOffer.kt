package com.karthik.myride.driver.native

import org.json.JSONObject
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * One trip the backend is currently offering this driver.
 *
 * [rawJson] is the untouched object from `/api/drivers/available-ride`. It is
 * carried through to Flutter verbatim so the in-app ride dialog keeps rendering
 * from exactly the same shape it does today — this class only extracts the few
 * fields the *notification* needs, and must never become the app's model of a
 * ride.
 */
data class RideOffer(
    val id: String,
    val fare: Double?,
    /** How far the driver is from the pickup, in km. */
    val pickupDistanceKm: Double?,
    /** Length of the trip itself, in km. */
    val tripDistanceKm: Double?,
    val durationMin: Double?,
    val paymentMethod: String?,
    val pickup: String?,
    val drop: String?,
    /**
     * What kind of trip this is — see [Category]. Every other field looks the
     * same across the three, so this is the only thing in the notification that
     * tells the driver whether a person or a package is waiting.
     */
    val category: Category,
    /** "One Way" / "Round Trip", when the offer says. */
    val tripType: String?,
    /** Package facts, only ever read for a [Category.PARCEL] offer. */
    val parcelType: String?,
    val parcelWeightKg: Double?,
    val parcelIsFragile: Boolean,
    /**
     * How many places the driver collects from — more than one only for a
     * CITY ride whose `pickupPoints` lists them. See [stopsOf].
     */
    val pickupCount: Int = 1,
    /** Readable addresses of every pickup after the first, in visiting order. */
    val extraPickups: List<String> = emptyList(),
    val rawJson: String,
    val receivedAtMs: Long = System.currentTimeMillis(),
) {

    /** Mirrors `RideCategory` in lib/models/ride_type.dart. */
    enum class Category(val label: String) {
        CITY("City Ride"),
        INTERCITY("Intercity Ride"),
        PARCEL("Parcel Delivery"),
        OTHER("Ride Request"),
    }

    /**
     * One stop, mirroring `RideStop` in lib/models/ride_stops.dart.
     *
     * The Dart parser draws the in-app ride request from the same payload this
     * one draws the notification from, so the two must agree on which stops a
     * ride has. Change them together; the reference ride for both is
     * test/fixtures/available_ride_multi_pickup.json, which
     * test/ride_stops_test.dart checks on the Dart side.
     */
    data class Stop(
        val lat: Double,
        val lng: Double,
        val address: String,
        val name: String,
        val label: String,
    )

    fun hasMultiplePickups(): Boolean = pickupCount > 1

    /** "2 pickups" — null for a ride with one. */
    private fun pickupCountText(): String? =
        if (hasMultiplePickups()) pickupCount.toString() + " pickups" else null

    fun fareText(): String? = fare?.let {
        if (it % 1.0 == 0.0) "₹" + it.roundToInt() else "₹" + String.format(Locale.US, "%.2f", it)
    }

    /** "New parcel delivery · ₹268" — the type leads, not a generic "ride". */
    fun notificationTitle(): String {
        val what = "New " + category.label.lowercase(Locale.ROOT)
        val f = fareText() ?: return what
        return what + " · " + f
    }

    /**
     * The type line on the card: "PARCEL DELIVERY · OTHER · 10 KG · FRAGILE",
     * "INTERCITY RIDE · ONE WAY", "CITY RIDE".
     *
     * Parcel facts are only appended for a parcel: a city ride carries a
     * `parcelDetails` node too, filled with defaults, and a passenger trip
     * labelled "1 kg" would read as a bug.
     */
    fun typeLine(): String {
        val parts = mutableListOf(category.label)
        // "CITY RIDE · 2 PICKUPS": the extra stop is part of what the driver
        // is agreeing to, so it sits with the trip type, above the fare.
        pickupCountText()?.let { parts.add(it) }
        if (category == Category.INTERCITY) {
            tripType?.let { parts.add(it) }
        }
        if (category == Category.PARCEL) {
            parcelType?.let { parts.add(it) }
            parcelWeightText()?.let { parts.add(it) }
            if (parcelIsFragile) parts.add("Fragile")
        }
        return parts.joinToString(" · ").uppercase(Locale.ROOT)
    }

    private fun parcelWeightText(): String? = parcelWeightKg?.takeIf { it > 0.0 }?.let {
        if (it % 1.0 == 0.0) it.roundToInt().toString() + " kg"
        else String.format(Locale.US, "%.1f kg", it)
    }

    /**
     * How far the driver is from the pickup.
     *
     * A zero or near-zero reading is real — the dispatcher offers the closest
     * driver — and "0.0 km away" reads like a bug, so it is worded rather than
     * formatted.
     */
    fun pickupDistanceText(): String? = pickupDistanceKm?.let {
        if (it < 0.1) "nearby" else String.format(Locale.US, "%.1f km away", it)
    }

    fun tripDistanceText(): String? = tripDistanceKm?.let {
        String.format(Locale.US, "%.1f km trip", it)
    }

    /**
     * The single line the shade shows before the driver expands the
     * notification. Pickup distance leads, because "how far do I have to go to
     * start this" is the first thing a driver decides on.
     */
    fun collapsedLine(): String {
        val parts = mutableListOf<String>()
        // Read unexpanded too — a second stop is not something to find out
        // about after accepting.
        pickupCountText()?.let { parts.add(it) }
        // A fragile or heavy package changes whether the driver can take the
        // trip at all, so it goes on the one line they read unexpanded.
        if (category == Category.PARCEL) {
            listOfNotNull(
                parcelWeightText(),
                if (parcelIsFragile) "Fragile" else null,
            ).takeIf { it.isNotEmpty() }?.let { parts.add(it.joinToString(" · ")) }
        }
        if (category == Category.INTERCITY) {
            tripType?.let { parts.add(it) }
        }
        pickupDistanceText()?.let { parts.add("Pickup " + it) }
        pickup?.let { parts.add(it) }
        return if (parts.isEmpty()) "Tap to review this trip" else parts.joinToString(" · ")
    }

    /** "Pickup · nearby" — the row heading above the pickup address. */
    fun pickupLabel(): String =
        (if (hasMultiplePickups()) "Pickup 1" else "Pickup") +
            (pickupDistanceText()?.let { " · " + it } ?: "")

    /** "Pickup 2" for the first of [extraPickups]. */
    fun extraPickupLabel(index: Int): String = "Pickup " + (index + 2)

    /** "Drop · 7.3 km trip" */
    fun dropLabel(): String =
        "Drop" + (tripDistanceText()?.let { " · " + it } ?: "")

    /** "20 min · CASH" — the distances have their own lines now. */
    fun metaLine(): String? {
        val parts = mutableListOf<String>()
        durationMin?.let { parts.add(it.roundToInt().toString() + " min") }
        paymentMethod?.takeIf { it.isNotBlank() }?.let { parts.add(it.uppercase(Locale.ROOT)) }
        return if (parts.isEmpty()) null else parts.joinToString(" · ")
    }

    /** Short enough for the ongoing notification's one line. */
    fun ongoingDetail(): String? = listOfNotNull(
        category.label,
        fareText(),
        pickupDistanceText(),
        pickup,
    ).joinToString(" · ").ifBlank { null }

    fun secondsRemaining(ttlMs: Long): Int =
        ((ttlMs - (System.currentTimeMillis() - receivedAtMs)) / 1000L)
            .coerceAtLeast(0L)
            .toInt()

    fun isExpired(ttlMs: Long): Boolean =
        System.currentTimeMillis() - receivedAtMs >= ttlMs

    fun toEventMap(): Map<String, Any?> = mapOf(
        "rideId" to id,
        "category" to category.name,
        "fare" to fare,
        "pickupDistanceKm" to pickupDistanceKm,
        "tripDistanceKm" to tripDistanceKm,
        "durationMin" to durationMin,
        "paymentMethod" to paymentMethod,
        "pickup" to pickup,
        "drop" to drop,
        "ride" to rawJson,
        "receivedAt" to receivedAtMs,
    )

    companion object {

        /**
         * Longest address the notification will carry, per endpoint.
         *
         * Sized for the custom card, whose address rows wrap to two lines at
         * 15sp — roughly 30 characters each. The old single-line budget was less
         * than half this.
         */
        private const val MAX_ADDRESS_CHARS = 58

        /** How many comma-separated components of an address to keep. */
        private const val MAX_ADDRESS_PARTS = 3

        /** Returns null when the object carries no usable ride id. */
        fun fromJson(obj: JSONObject): RideOffer? {
            val id = obj.optString("_id").ifBlank { obj.optString("id") }
            if (id.isBlank()) return null

            val category = categoryOf(obj)
            val parcel = obj.optJSONObject("parcelDetails")
                .takeIf { category == Category.PARCEL }
            val pickups = stopsOf(obj, "pickupPoints", "pickup", category)

            return RideOffer(
                id = id,
                fare = obj.optDoubleOrNull("estimatedFare")
                    ?: obj.optDoubleOrNull("finalFare")
                    ?: obj.optDoubleOrNull("rideFare"),
                pickupDistanceKm = obj.optDoubleOrNull("pickupDistance"),
                // `distance` is the older field name and is no longer sent; it
                // stays as a fallback so an older backend build still shows a
                // trip length rather than nothing.
                tripDistanceKm = obj.optDoubleOrNull("dropDistance")
                    ?: obj.optDoubleOrNull("distance"),
                durationMin = obj.optDoubleOrNull("duration"),
                paymentMethod = obj.optString("paymentMethod").takeIf { it.isNotBlank() },
                pickup = describePoint(obj.optJSONObject("pickup")),
                drop = describePoint(obj.optJSONObject("drop")),
                category = category,
                tripType = titleCase(obj.optString("tripType")),
                parcelType = titleCase(parcel?.optString("parcelType") ?: ""),
                parcelWeightKg = parcel?.optDoubleOrNull("weightKg"),
                parcelIsFragile = parcel?.optBoolean("isFragile", false) ?: false,
                // The pickup row keeps reading `pickup`, which is pickupPoints[0]
                // on a multi-pickup ride, so only the pickups after it are added.
                pickupCount = pickups.size.coerceAtLeast(1),
                extraPickups = pickups.drop(1).map { describeStop(it) },
                rawJson = obj.toString(),
            )
        }

        /**
         * A ride's stops from the [listKey] array (`pickupPoints`), falling back
         * to the single [singleKey] node (`pickup`) when the array gives none.
         *
         * Mirrors `RideStops.fromRide`: only a CITY ride reads the array. The
         * customer app offers a second pickup nowhere else, so any other ride
         * is still driven pickup, then drop.
         */
        fun stopsOf(obj: JSONObject, listKey: String, singleKey: String, category: Category): List<Stop> {
            val listed = obj.optJSONArray(listKey).takeIf { category == Category.CITY }
            if (listed != null) {
                val parsed = (0 until listed.length())
                    .mapNotNull { stopOf(listed.optJSONObject(it)) }
                if (parsed.isNotEmpty()) return parsed
            }
            return listOfNotNull(stopOf(obj.optJSONObject(singleKey)))
        }

        /**
         * Reads one stop, or null when it has no usable coordinates. Mirrors
         * `RideStop.fromJson`, which accepts:
         *  - `{coordinates: [lng, lat], address}` — a `pickupPoints` entry;
         *  - `{location: {coordinates: [lng, lat]}, address}` — `pickup`/`drop`;
         *  - `{lat, lng, address}` — points written by other booking flows.
         *
         * `coordinates` is GeoJSON: longitude first.
         */
        fun stopOf(raw: JSONObject?): Stop? {
            if (raw == null) return null
            val coords = raw.optJSONArray("coordinates")
                ?: raw.optJSONObject("location")?.optJSONArray("coordinates")

            val point = (if (coords != null && coords.length() >= 2)
                usablePoint(lat = coords.optDouble(1), lng = coords.optDouble(0))
            else null)
                ?: usablePoint(
                    lat = raw.optDouble("lat", Double.NaN),
                    lng = raw.optDouble("lng", Double.NaN),
                )
                ?: return null

            return Stop(
                lat = point.first,
                lng = point.second,
                address = cleanText(raw.optString("address")),
                name = cleanText(raw.optString("name")),
                label = cleanText(raw.optString("label")),
            )
        }

        /** (lat, lng) when the pair is a real place. NaN stands for missing. */
        private fun usablePoint(lat: Double, lng: Double): Pair<Double, Double>? {
            if (!lat.isFinite() || !lng.isFinite()) return null
            if (abs(lat) > 90.0 || abs(lng) > 180.0) return null
            // 0,0 is where an unset point lands, not a place anyone is collected from.
            if (lat == 0.0 && lng == 0.0) return null
            return Pair(lat, lng)
        }

        /** optString() spells a JSON null as "null". */
        private fun cleanText(value: String?): String {
            val raw = value?.trim().orEmpty()
            return if (raw.equals("null", ignoreCase = true)) "" else raw
        }

        /** Same wording rules as [describePoint], for a parsed [Stop]. */
        private fun describeStop(stop: Stop): String {
            for (text in arrayOf(stop.address, stop.name, stop.label)) {
                if (text.isNotBlank()) return shortenAddress(text)
            }
            return String.format(Locale.US, "%.5f, %.5f", stop.lat, stop.lng)
        }

        /**
         * Reads the ride's `category`, matching `RideTypeInfo.categoryOf` on the
         * Dart side so the notification and the in-app dialog never disagree
         * about what a trip is.
         */
        fun categoryOf(obj: JSONObject): Category {
            val value = obj.optString("category").trim().uppercase(Locale.ROOT)

            // INTERCITY is tested before CITY: it contains it.
            if (value.contains("PARCEL") || value.contains("COURIER") ||
                value.contains("DELIVERY")
            ) {
                return Category.PARCEL
            }
            if (value.contains("INTERCITY") || value.contains("INTER_CITY") ||
                value.contains("OUTSTATION")
            ) {
                return Category.INTERCITY
            }
            if (value.contains("CITY") || value.contains("LOCAL") ||
                value.contains("NORMAL") || value.contains("RIDE")
            ) {
                return Category.CITY
            }
            if (value.isNotBlank() && value != "NULL") return Category.OTHER

            // No category at all — an older backend build. The geo-fence flag is
            // the only other honest signal; a `parcelDetails` node is not one,
            // because a city ride carries that too, filled with defaults.
            return if (obj.optBoolean("isGeoFenceIntercity", false)) {
                Category.INTERCITY
            } else {
                Category.CITY
            }
        }

        /** `ONE_WAY` → `One Way`. Null for an empty or "null" value. */
        private fun titleCase(value: String?): String? {
            val raw = value?.trim().orEmpty()
            if (raw.isBlank() || raw.equals("null", ignoreCase = true)) return null
            return raw.split('_', '-', ' ')
                .filter { it.isNotBlank() }
                .joinToString(" ") { word ->
                    word.lowercase(Locale.ROOT)
                        .replaceFirstChar { it.uppercase(Locale.ROOT) }
                }
        }

        private fun formatKm(km: Double): String =
            if (km < 0.1) "nearby" else String.format(Locale.US, "%.1f km", km)

        /**
         * A readable one-liner for a ride endpoint.
         *
         * Prefers whatever address the backend already resolved. Reverse
         * geocoding here would mean a network round trip per poll on the
         * service's push path, so coordinates are the fallback — the in-app
         * dialog still reverse-geocodes for the full view.
         */
        private fun describePoint(point: JSONObject?): String? {
            if (point == null) return null

            for (key in arrayOf("address", "name", "placeName", "formattedAddress")) {
                val value = point.optString(key)
                if (value.isNotBlank() && value != "null") return shortenAddress(value)
            }

            val coords = point.optJSONObject("location")?.optJSONArray("coordinates")
            if (coords != null && coords.length() >= 2) {
                val lng = coords.optDouble(0)
                val lat = coords.optDouble(1)
                if (!lat.isNaN() && !lng.isNaN()) {
                    return String.format(Locale.US, "%.5f, %.5f", lat, lng)
                }
            }
            return null
        }

        /**
         * Trims a full postal address down to the part a driver actually reads.
         *
         * "01, KRCR Colony Rd, Bachupally, Hyderabad, Telangana 500118, India"
         * becomes "KRCR Colony Rd, Bachupally". The country, the state-and-PIN
         * tail and a bare plot number carry nothing at a glance, and leaving
         * them in is what pushed the drop line off the notification entirely.
         */
        private fun shortenAddress(address: String): String {
            val parts = address.split(',')
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .filterNot { it.equals("India", ignoreCase = true) }
                // "Telangana 500118" and any other component carrying a PIN.
                .filterNot { PIN_CODE.containsMatchIn(it) }
                // Bare plot/house numbers: "01", "12-4", "3B".
                .filterNot { PLOT_NUMBER.matches(it) }

            // Everything was stripped — an address of nothing but a number and a
            // PIN. Better to show the original than an empty line.
            if (parts.isEmpty()) return truncate(address)

            return truncate(parts.take(MAX_ADDRESS_PARTS).joinToString(", "))
        }

        private fun truncate(value: String): String =
            if (value.length <= MAX_ADDRESS_CHARS) value
            else value.take(MAX_ADDRESS_CHARS - 1).trimEnd(' ', ',', '-') + "…"

        private val PIN_CODE = Regex("\\b\\d{6}\\b")
        private val PLOT_NUMBER = Regex("\\d+[A-Za-z]?(?:[-/]\\d+[A-Za-z]?)*")

        /** optDouble() reports a missing key as NaN, which is not a fare. */
        private fun JSONObject.optDoubleOrNull(key: String): Double? {
            if (!has(key) || isNull(key)) return null
            val value = optDouble(key, Double.NaN)
            return if (value.isNaN()) null else value
        }
    }
}
