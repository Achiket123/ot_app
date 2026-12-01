class UserModel {
  final int ID;
  final String name;
  final String email;

  UserModel({required this.ID, required this.name, required this.email});
  factory UserModel.fromMap(Map<String, dynamic> map) {
    return UserModel(ID: map["ID"], name: map["name"], email: map["email"]);
  }
}
