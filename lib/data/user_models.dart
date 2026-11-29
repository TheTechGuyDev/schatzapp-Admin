/// User models shared by the live Users screens and the remaining sample
/// data (disputes, support) until those modules go live.
library;

enum AccountStatus { active, inactive, restricted, suspended, blocked, deleted }

extension AccountStatusX on AccountStatus {
  String get label => switch (this) {
    AccountStatus.active => 'Active',
    AccountStatus.inactive => 'Inactive',
    AccountStatus.restricted => 'Restricted',
    AccountStatus.suspended => 'Suspended',
    AccountStatus.blocked => 'Blocked',
    AccountStatus.deleted => 'Deleted',
  };
}

class AdminUser {
  AdminUser({
    required this.id,
    required this.name,
    required this.username,
    required this.email,
    required this.phone,
    required this.accountNo,
    required this.sfzNo,
    required this.countryCode,
    required this.country,
    required this.status,
    required this.kyc,
    required this.joined,
    required this.lastActive,
    required this.lastLogin,
    required this.balance,
    this.walletRestricted = false,
    this.flagged = false,
    this.walletBlocks = const [],
    this.statusUntil,
    this.hasWallet = true,
    this.avatarUrl,
    this.lastSeen,
  });

  final String id;
  final String name;
  final String username;
  final String email;
  final String phone;
  final String accountNo;
  final String sfzNo;
  final String countryCode;
  final String country;
  AccountStatus status;
  final String kyc;
  final String joined;
  final String lastActive;
  final String lastLogin;
  final String balance;
  bool walletRestricted;
  bool flagged;

  /// Blocked wallet actions: transfers, withdrawals, topups, giftcards, airtime.
  List<String> walletBlocks;
  DateTime? statusUntil;
  final bool hasWallet;
  final String? avatarUrl;
  final DateTime? lastSeen;

  /// Administrative history for this user (newest first). Actions taken in
  /// the UI are added here so the history tab updates immediately.
  final List<AdminAction> history = [];

  bool matches(String q) {
    if (q.isEmpty) return true;
    final s = q.toLowerCase();
    return [
      name,
      username,
      email,
      phone,
      accountNo,
      sfzNo,
      id,
    ].any((v) => v.toLowerCase().contains(s));
  }
}

class AdminAction {
  AdminAction({
    required this.action,
    required this.reason,
    required this.admin,
    required this.role,
    required this.when,
    required this.from,
    required this.to,
  });

  final String action;
  final String reason;
  final String admin;
  final String role;
  final String when;
  final String from;
  final String to;
}

class DeviceRecord {
  const DeviceRecord(
    this.type,
    this.model,
    this.os,
    this.appVersion,
    this.deviceId,
    this.firstSeen,
    this.lastLogin,
    this.lastLogout,
    this.current,
  );
  final String type;
  final String model;
  final String os;
  final String appVersion;
  final String deviceId;
  final String firstSeen;
  final String lastLogin;
  final String lastLogout;
  final bool current;
}

class LoginRecord {
  const LoginRecord(
    this.when,
    this.event,
    this.device,
    this.ip,
    this.location,
    this.ok,
  );
  final String when;
  final String event;
  final String device;
  final String ip;
  final String location;
  final bool ok;
}

class UserTx {
  const UserTx(
    this.ref,
    this.when,
    this.type,
    this.direction,
    this.amount,
    this.fee,
    this.counterparty,
    this.provider,
    this.status,
    this.description,
  );
  final String ref;
  final String when;
  final String type;

  /// 'in' or 'out'
  final String direction;
  final String amount;
  final String fee;
  final String counterparty;
  final String provider;
  final String status;
  final String description;
}

class CaseRecord {
  const CaseRecord(
    this.ref,
    this.kind,
    this.category,
    this.opened,
    this.status,
    this.assignee,
  );
  final String ref;

  /// 'Complaint' or 'Dispute'
  final String kind;
  final String category;
  final String opened;
  final String status;
  final String assignee;
}

class SecurityAlert {
  const SecurityAlert(this.title, this.detail, this.when, this.critical);
  final String title;
  final String detail;
  final String when;
  final bool critical;
}

class InvestigationNote {
  InvestigationNote(this.text, this.author, this.when);
  final String text;
  final String author;
  final String when;
}

