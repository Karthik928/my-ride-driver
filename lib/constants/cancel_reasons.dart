/// Why a driver is cancelling a ride they accepted, before the trip starts.
///
/// Each preset is sent to `POST /api/rides/cancel` exactly as written. The
/// backend takes `reason` as free text — the rider app sends its own sentences
/// to the same endpoint — so there is no reason-code enum to map these to.
class DriverCancelReasons {
  static const presets = <String>[
    'Customer unreachable / not answering calls',
    'Customer asked me to cancel',
    'Customer not at pickup location',
    'Vehicle issue / breakdown',
    'Personal emergency',
    'Safety/security concern',
    'Unable to reach pickup location (road blocked/restricted access)',
  ];

  /// The option that reveals a text field. What the driver types there is
  /// sent as the reason, not this label.
  static const other = 'Other';

  /// Every option, in the order the sheet lists them.
  static const all = <String>[...presets, other];

  /// Longest free-text reason the sheet accepts.
  static const otherMaxLength = 200;
}
