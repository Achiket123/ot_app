class ResponseModel<T> {
  final int StatusCode;
  final T? body;
  ResponseModel({required this.StatusCode, this.body});
}
