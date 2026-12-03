class UserModel {
  final int ID;
  final String name;
  final String email;

  UserModel({required this.ID, required this.name, required this.email});

  factory UserModel.fromMap(Map<String, dynamic> map) {
    final rawId = map["id"] ?? map["ID"];
    return UserModel(
      ID: rawId is int ? rawId : (rawId as num).toInt(),
      name: (map["name"] ?? "") as String,
      email: (map["email"] ?? "") as String,
    );
  }

  Map<String, dynamic> toMap() {
    return {"id": ID, "name": name, "email": email};
  }
}
