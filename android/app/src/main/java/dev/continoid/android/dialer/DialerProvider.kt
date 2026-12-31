package dev.continoid.android.dialer

import android.Manifest
import android.annotation.SuppressLint
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.CallLog
import android.provider.ContactsContract
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.telephony.PhoneNumberUtils
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import dev.continoid.android.BuildGates
import dev.continoid.android.smallPhonePhoto
import dev.continoid.android.sms.SimInfo
import java.io.ByteArrayOutputStream

/*
 * Reads contacts, WhatsApp's contact rows, the call log and the SIMs for the Calls window, only when
 * a Mac asks, and keeps nothing. Nothing read here is logged.
 */
class DialerProvider(private val context: Context) {
    private val resolver = context.contentResolver

    fun granted(permission: String): Boolean = context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    val canPlace: Boolean get() = granted(Manifest.permission.CALL_PHONE)

    val contactsAccess: Access
        get() = when {
            !BuildGates.contacts -> Access.UNAVAILABLE
            granted(Manifest.permission.READ_CONTACTS) -> Access.ON
            else -> Access.OFF
        }

    val recentsAccess: Access
        get() = when {
            !BuildGates.callLog -> Access.UNAVAILABLE
            granted(Manifest.permission.READ_CALL_LOG) -> Access.ON
            else -> Access.OFF
        }

    /** WhatsApp or WhatsApp Business is on this phone (the manifest's <queries> names both). */
    fun whatsAppInstalled(): Boolean = WhatsAppApp.entries.any { app ->
        runCatching { context.packageManager.getPackageInfo(app.packageName, 0) }.isSuccess
    }

    /** Contacts whose name or number matches [query], with their WhatsApp call rows. */
    fun contacts(query: String): List<DialerContact> = readContacts(query, null).contacts

    fun browseContacts(offset: Int): ContactPage = readContacts("", offset)

    private fun readContacts(query: String, offset: Int?): ContactPage {
        if (contactsAccess != Access.ON) return ContactPage(emptyList(), emptyMap(), null)
        val uri = if (offset == null) Uri.withAppendedPath(ContactsContract.CommonDataKinds.Phone.CONTENT_FILTER_URI, Uri.encode(query))
            else ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val order = if (offset == null) null else
            "${ContactsContract.Contacts.SORT_KEY_PRIMARY} ASC, ${ContactsContract.Data.CONTACT_ID} ASC, ${ContactsContract.Data._ID} ASC"
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER,
            ContactsContract.CommonDataKinds.Phone.TYPE,
            ContactsContract.CommonDataKinds.Phone.LABEL,
            ContactsContract.CommonDataKinds.Phone.STARRED,
        )
        val cursor = query(uri, projection, null, null, order) ?: error("Contacts unavailable")
        return readContactPage(cursor, offset)
    }

    /** Offsets count provider rows, including multiple numbers belonging to one person. */
    internal fun readContactPage(cursor: Cursor, offset: Int?): ContactPage {
        val rows = ArrayList<ContactRow>()
        val offsets = linkedMapOf<Long, Int>()
        var next: Int? = null
        cursor.use {
            if (offset != null && offset > 0) cursor.moveToPosition(offset - 1)
            var read = 0
            while (cursor.moveToNext()) {
                val id = cursor.getLong(0)
                if (offset != null && id !in offsets && (read >= ROWS_READ_MAX || offsets.size >= DialerLimits.CONTACTS_MAX)) {
                    next = cursor.position
                    break
                }
                if (read >= ROWS_READ_MAX) {
                    if (offset != null && offsets.size > 1) {
                        val partialOffset = offsets.remove(id)
                        rows.removeAll { it.contactId == id }
                        next = partialOffset ?: cursor.position
                        break
                    }
                    if (offset == null) {
                        next = cursor.position
                        break
                    }
                    // Single contact exceeds ROWS_READ_MAX: skip its remaining rows to avoid splitting or stalling.
                    continue
                }
                read++
                val number = cursor.getString(2)?.trim().orEmpty()
                if (number.isEmpty()) continue
                offsets.putIfAbsent(id, cursor.position)
                val label = runCatching {
                    ContactsContract.CommonDataKinds.Phone.getTypeLabel(context.resources, cursor.getInt(3), cursor.getString(4)).toString()
                }.getOrNull()
                rows += ContactRow(id, cursor.getString(1), cursor.getInt(5) == 1, number = DialerNumber(number, label))
            }
        }
        if (offsets.isNotEmpty() && whatsAppInstalled()) rows += whatsAppRows(offsets.keys.toList())
        val contacts = groupContacts(rows)
        return ContactPage(if (offset == null) contacts else contacts.sortedBy { offsets[it.id] }, offsets, next)
    }

    /** A small thumbnail for an already matched contact. The body of the contact stays on Android. */
    fun contactPhoto(id: Long): String? {
        if (contactsAccess != Access.ON) return null
        return runCatching {
            val contact = ContentUris.withAppendedId(ContactsContract.Contacts.CONTENT_URI, id)
            val bytes = ContactsContract.Contacts.openContactPhotoInputStream(resolver, contact, false)?.use { stream ->
                val result = ByteArrayOutputStream()
                val buffer = ByteArray(4096)
                while (result.size() <= 32_768) {
                    val count = stream.read(buffer)
                    if (count == -1) break
                    result.write(buffer, 0, count)
                }
                result.toByteArray().takeIf { it.size <= 32_768 }
            } ?: return null
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
            if (options.outWidth !in 1..512 || options.outHeight !in 1..512) return null
            val original = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
            try { smallPhonePhoto(original, 40, DialerLimits.CONTACT_PHOTO_MAX_BASE64) }
            finally { original.recycle() }
        }.getOrNull()
    }

    fun recentPhoto(address: String): String? {
        if (contactsAccess != Access.ON || address.isBlank()) return null
        val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(address))
        val id = query(uri, arrayOf(ContactsContract.PhoneLookup._ID), null, null, null)?.use {
            if (it.moveToFirst()) it.getLong(0) else null
        } ?: return null
        return contactPhoto(id)
    }

    /** WhatsApp's voice and video call rows for these contacts. */
    private fun whatsAppRows(contactIds: List<Long>): List<ContactRow> {
        val types = WhatsAppApp.callTypes
        val selection = "${ContactsContract.Data.CONTACT_ID} IN (${contactIds.joinToString(",") { "?" }}) AND " +
            "${ContactsContract.Data.MIMETYPE} IN (${types.joinToString(",") { "?" }})"
        val args = (contactIds.map(Long::toString) + types).toTypedArray()
        val projection = arrayOf(
            ContactsContract.Data._ID, ContactsContract.Data.CONTACT_ID, ContactsContract.Data.MIMETYPE,
            ContactsContract.Data.DATA1, ContactsContract.Data.DATA3, ContactsContract.Data.DISPLAY_NAME,
            ContactsContract.Data.STARRED,
        )
        val rows = ArrayList<ContactRow>()
        query(ContactsContract.Data.CONTENT_URI, projection, selection, args, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                val (_, video) = WhatsAppApp.forType(cursor.getString(2)) ?: continue
                val address = whatsAppNumber(cursor.getString(3)) ?: summaryNumber(cursor.getString(4)) ?: continue
                rows += ContactRow(cursor.getLong(1), cursor.getString(5), cursor.getInt(6) == 1, whatsApp = address to WhatsAppCall(cursor.getLong(0), video))
            }
        }
        return rows
    }

    /** The MIME type and name of one data row, for a WhatsApp call the Mac asked for. */
    fun dataRow(dataId: Long): Pair<String, String?>? {
        if (contactsAccess != Access.ON) return null
        val projection = arrayOf(ContactsContract.Data.MIMETYPE, ContactsContract.Data.DISPLAY_NAME)
        return query(ContactsContract.Data.CONTENT_URI, projection, "${ContactsContract.Data._ID} = ?", arrayOf(dataId.toString()), null)?.use { cursor ->
            if (cursor.moveToFirst()) (cursor.getString(0) ?: return@use null) to cursor.getString(1) else null
        }
    }

    /** The newest [limit] calls in the call log. */
    @SuppressLint("MissingPermission")
    fun recents(limit: Int): List<RecentCall> {
        if (recentsAccess != Access.ON) return emptyList()
        val projection = arrayOf(
            CallLog.Calls._ID, CallLog.Calls.NUMBER, CallLog.Calls.CACHED_NAME, CallLog.Calls.TYPE, CallLog.Calls.DATE,
            CallLog.Calls.DURATION, CallLog.Calls.PHONE_ACCOUNT_ID, CallLog.Calls.NUMBER_PRESENTATION,
        )
        val accounts = accountSubIds()
        val calls = ArrayList<RecentCall>()
        query(CallLog.Calls.CONTENT_URI, projection, null, null, "${CallLog.Calls.DATE} DESC")?.use { cursor ->
            while (cursor.moveToNext() && calls.size < limit) {
                val id = cursor.getLong(0).takeIf { it >= 1 } ?: continue
                val allowed = cursor.getInt(7) == CallLog.Calls.PRESENTATION_ALLOWED
                val address = if (allowed) cursor.getString(1)?.trim().orEmpty() else ""
                val account = cursor.getString(6)
                calls += RecentCall(
                    id = id,
                    address = address.take(DialerLimits.ADDRESS_MAX),
                    name = cursor.getString(2)?.trim()?.takeIf { allowed && it.isNotEmpty() },
                    type = RecentType.fromCallLog(cursor.getInt(3)),
                    date = cursor.getLong(4),
                    duration = cursor.getLong(5),
                    subId = account?.let { accounts[it] ?: it.toIntOrNull()?.takeIf { sub -> sub >= 0 } },
                )
            }
        }
        return calls
    }

    /** The phone's active SIMs, when Android lets Continoid list them (READ_PHONE_STATE). */
    @SuppressLint("MissingPermission")
    fun sims(): List<SimInfo> {
        if (!granted(Manifest.permission.READ_PHONE_STATE)) return emptyList()
        val manager = context.getSystemService(SubscriptionManager::class.java) ?: return emptyList()
        return runCatching {
            manager.activeSubscriptionInfoList.orEmpty().map { info ->
                SimInfo(info.subscriptionId, info.simSlotIndex.coerceIn(0, 3), (info.displayName ?: info.carrierName ?: "").toString())
            }.sortedBy { it.slot }.take(DialerLimits.SIMS_MAX)
        }.getOrDefault(emptyList())
    }

    /** Telecom's phone account for a SIM, or null when it cannot be matched (then the default is used). */
    @SuppressLint("MissingPermission")
    fun phoneAccount(subId: Int): PhoneAccountHandle? {
        if (!granted(Manifest.permission.READ_PHONE_STATE)) return null
        val telecom = context.getSystemService(TelecomManager::class.java) ?: return null
        val handles = runCatching { telecom.callCapablePhoneAccounts }.getOrNull().orEmpty()
        return handles.firstOrNull { subIdOf(it) == subId }
    }

    /** Phone account ID to subId, for the call log's PHONE_ACCOUNT_ID. */
    @SuppressLint("MissingPermission")
    private fun accountSubIds(): Map<String, Int> {
        if (!granted(Manifest.permission.READ_PHONE_STATE)) return emptyMap()
        val telecom = context.getSystemService(TelecomManager::class.java) ?: return emptyMap()
        return runCatching { telecom.callCapablePhoneAccounts }.getOrNull().orEmpty()
            .mapNotNull { handle -> subIdOf(handle)?.let { handle.id to it } }.toMap()
    }

    @SuppressLint("MissingPermission")
    private fun subIdOf(handle: PhoneAccountHandle): Int? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val telephony = context.getSystemService(TelephonyManager::class.java) ?: return null
            return runCatching { telephony.getSubscriptionId(handle) }.getOrNull()?.takeIf { it != SubscriptionManager.INVALID_SUBSCRIPTION_ID }
        }
        // Before Android 11 the SIM's phone account ID is its subId or its ICCID.
        handle.id.toIntOrNull()?.let { return it }
        val manager = context.getSystemService(SubscriptionManager::class.java) ?: return null
        return runCatching { manager.activeSubscriptionInfoList.orEmpty().firstOrNull { it.iccId == handle.id }?.subscriptionId }.getOrNull()
    }

    fun emergency(number: String): Boolean {
        val telephony = context.getSystemService(TelephonyManager::class.java)
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && telephony != null) {
                telephony.isEmergencyNumber(number)
            } else {
                @Suppress("DEPRECATION")
                PhoneNumberUtils.isEmergencyNumber(number)
            }
        }.getOrDefault(true)
    }

    private fun query(uri: Uri, projection: Array<String>, selection: String?, args: Array<String>?, order: String?): Cursor? =
        runCatching { resolver.query(uri, projection, selection, args, order) }.getOrNull()

    companion object {
        /** Phone rows read for one search before grouping. */
        const val ROWS_READ_MAX = 200

        /** The number in a row summary such as "Voice call +91 98765 43210", when the jid is missing. */
        fun summaryNumber(summary: String?): String? {
            val text = summary ?: return null
            val start = text.indexOfFirst { it == '+' || it.isDigit() }.takeIf { it >= 0 } ?: return null
            val digits = text.substring(start).filter(Char::isDigit)
            return if (digits.length in 3..15) "+$digits" else null
        }
    }
}
