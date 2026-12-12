# Backend acceptance test record

Run 12 December 2026 on Windows 11, PostgreSQL 16.16, Python 3.14, against a disposable validation database with migrations 001–007 applied. Fictional accounts and documents only.

Result: **48 passed, 0 failed** (`python -m pytest -q backend`). `database/test.sql` passed with the full migration sequence. Pytest reported two non-failing environment warnings (the installed TestClient deprecation and an inaccessible pre-existing cache directory).

| AT ID | Test | Result |
|---|---|---|
| AT-01 | `test_at01_public_signup_is_customer_only`, `test_at01_admin_grants_owner_by_phone_lookup` | Passed |
| AT-02 | `test_at02_admin_lock_and_restore_keeps_bookings` | Passed |
| AT-03 | `test_at03_only_published_vehicles_accept_bookings` | Passed |
| AT-04 | `test_at04_listing_returned_with_reason_then_resubmitted` | Passed |
| AT-05 | `test_at05_pickup_and_return_windows_and_closures` | Passed |
| AT-06 | `test_at06_maintenance_blocks_new_keeps_existing` | Passed |
| AT-07 | `test_at07_pickup_lead_limits` | Passed |
| AT-08 | `test_at08_duration_limits` (standard limits only) | Passed |
| AT-09 | `test_at09_25_hours_at_25_50_costs_51` | Passed |
| AT-10 | `test_at10_half_hour_slots_only` | Passed |
| AT-11 | `test_at11_simultaneous_bookings_never_overbook` (6 parallel requests, 1 accepted) | Passed |
| AT-12 | `test_at12_instant_confirmation` | Passed |
| AT-13 | `test_at13_later_listing_edits_keep_booking_snapshot` | Passed |
| AT-14 | `test_at14_reconfirmation_reminders` | Passed |
| AT-15–17 | `test_at15_to_at17_grace_rules` | Passed |
| AT-18 | `test_at18_no_show_releases_interval` | Passed |
| AT-19 | `test_at19_unpaid_fee_no_show_locks_customer`, `test_lifecycle` | Passed |
| AT-20 | `test_at20_missing_identity_blocks_handover` | Passed |
| AT-21 | `test_at21_cash_without_handover_is_not_active` | Passed |
| AT-22 | `test_at22_full_cash_pickup` | Passed |
| AT-23 | `test_at23_partial_cash_needs_owner_agreement` | Passed |
| AT-24 | `test_at24_cash_above_balance_rejected_and_correction_audited` | Passed |
| AT-25, AT-56, AT-58, AT-60, AT-61 | `test_at25_at56_at58_return_with_unpaid_balance` | Passed |
| AT-26 | `test_at26_agreed_damage_charge_recorded_separately` | Passed |
| AT-27 | `test_at27_one_review_after_completion`, `test_lifecycle` (Admin hides reported review) | Passed |
| AT-28, AT-31, AT-32, AT-67 | `test_at28_at67_payable_fee_holds_interval` | Passed |
| AT-29, AT-68, AT-70 | `test_at29_at68_at70_zero_fee_cancels_instantly_inside_24h` | Passed |
| AT-30, AT-69 | `test_at30_fee_revision_affects_future_bookings_only` | Passed |
| AT-33 | `test_at33_withdrawal_restores_reservation` | Passed |
| AT-34–36 | `test_at34_to_at36_modification_and_replacement` | Passed |
| AT-37 | `test_at37_active_extension` | Passed |
| AT-39 | `test_at39_admin_exceptional_cancellation` | Passed |
| AT-40 | `test_at40_document_download_permissions` | Passed |
| AT-41 | `test_at41_terminal_booking_documents_scheduled_for_deletion` | Passed |
| AT-42 | `test_at42_push_failure_keeps_in_app_notification` | Passed |
| AT-43 | `test_at43_timeline_visibility` | Passed |
| AT-44, AT-46, AT-48, AT-49, AT-62–66 | `test_at44_to_at49_owner_refund_obligation` | Passed |
| — | `test_notifications_read_state` (P19 read/unread) | Passed |
| — | `test_flow`, `test_lifecycle` (original Phase 5 tests, incl. password recovery) | Passed |

## Not yet covered by automated tests

- AT-38: extension beyond 30 days with consent.
- AT-45, AT-47: refund due date shown to the customer, and the Admin case view listing amounts.
- AT-50–55: physical document custody exceptions (an unreturned original has no report path yet). AT-55 is a legal check, not a software test.
- AT-57, AT-59: a partial payment at return, and an Owner report of unpaid Cash (the endpoint exists but is untested).
- Locked-account access: the business rule is still open, so locked users are blocked from every signed-in endpoint for now.

## Code review regression tests (`backend/test_review_fixes.py`)

| Check | Test | Result |
|---|---|---|
| Money and percentages are exact decimal strings (`"12.00"`), not floats | `test_money_is_sent_as_exact_decimal_strings` | Passed |
| One inconsistent booking is logged and skipped; other deadlines still expire to ST-06 | `test_one_broken_booking_does_not_block_the_deadline_job` | Passed |
| Owner is notified when a listing is published | `test_listing_approval_notifies_owner` | Passed |
| 422 responses name the invalid field without echoing values | `test_invalid_fields_are_named_without_values` | Passed |
| Owner-managed JPEG/PNG catalogue photos are visible to signed-in customers | `test_vehicle_catalogue_photos_are_owner_managed_and_visible_to_customers` | Passed |
| Search location text narrows available catalogue results | `test_search_filters_available_vehicles_by_location` | Passed |
| A closure can independently block pickup or return | `test_closure_can_target_only_pickup_or_only_return` | Passed |

Flutter: `flutter analyze` clean, `flutter test` 7 passed.
