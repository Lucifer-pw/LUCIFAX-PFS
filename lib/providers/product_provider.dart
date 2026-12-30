import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/product.dart';
import '../services/firebase_service.dart';

class ProductProvider extends ChangeNotifier {
  final FirebaseService _dbService = FirebaseService();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  List<Product> _products = [];
  bool _isLoading = true;
  StreamSubscription? _subscription;
  StreamSubscription? _authSubscription;

  List<Product> get products => _products;
  bool get isLoading => _isLoading;

  ProductProvider() {
    _authSubscription = _auth.authStateChanges().listen((user) {
      _subscription?.cancel();
      if (user != null) {
        _isLoading = true;
        notifyListeners();
        _subscription = _dbService.streamProducts().listen((productList) {
          _products = productList;
          _isLoading = false;
          notifyListeners();
        }, onError: (error) {
          debugPrint("Product stream error: $error");
        });
      } else {
        _products = [];
        _isLoading = false;
        notifyListeners();
      }
    });
  }

  Future<void> fetchProducts() async {
    notifyListeners();
  }

  Future<void> saveProduct(Product product, {bool logMutation = false, double? oldStock}) async {
    await _dbService.saveProduct(product, logMutation: logMutation, oldStock: oldStock);
  }

  Future<void> updateProductStockNote(
    Product product, {
    required String stockNote,
    required double physicalDiff,
  }) async {
    await _dbService.updateProductStockNote(
      product,
      stockNote: stockNote,
      physicalDiff: physicalDiff,
    );
  }

  Future<void> deleteProduct(String id) async {
    await _dbService.deleteProduct(id);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _authSubscription?.cancel();
    super.dispose();
  }
}
