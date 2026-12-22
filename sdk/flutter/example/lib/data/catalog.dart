import '../models/product.dart';

const categories = ['All', 'Shoes', 'Shirts', 'Bags', 'Watches'];

const products = <Product>[
  Product(
    id: 'p1',
    name: 'Trail Runner',
    category: 'Shoes',
    price: 89.0,
    rating: 4.5,
    inStock: true,
    sizes: ['7', '8', '9', '10'],
  ),
  Product(
    id: 'p2',
    name: 'Oxford Shirt',
    category: 'Shirts',
    price: 45.0,
    rating: 4.1,
    inStock: true,
    sizes: ['S', 'M', 'L', 'XL'],
  ),
  Product(
    id: 'p3',
    name: 'Canvas Backpack',
    category: 'Bags',
    price: 60.0,
    rating: 4.7,
    inStock: false,
    sizes: ['One size'],
  ),
  Product(
    id: 'p4',
    name: 'Field Watch',
    category: 'Watches',
    price: 150.0,
    rating: 4.8,
    inStock: true,
    sizes: ['38mm', '42mm'],
  ),
  Product(
    id: 'p5',
    name: 'Court Sneaker',
    category: 'Shoes',
    price: 75.0,
    rating: 3.9,
    inStock: true,
    sizes: ['8', '9', '10', '11'],
  ),
];
