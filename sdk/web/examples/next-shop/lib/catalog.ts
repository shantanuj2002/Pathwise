export type Product = {
  id: string;
  name: string;
  category: string;
  price: number;
  rating: number;
  inStock: boolean;
  sizes: string[];
};

export const categories = ['All', 'Shoes', 'Shirts', 'Bags', 'Watches'];

export const products: Product[] = [
  { id: 'p1', name: 'Trail Runner', category: 'Shoes', price: 89, rating: 4.5, inStock: true, sizes: ['7', '8', '9', '10'] },
  { id: 'p2', name: 'Oxford Shirt', category: 'Shirts', price: 45, rating: 4.1, inStock: true, sizes: ['S', 'M', 'L', 'XL'] },
  { id: 'p3', name: 'Canvas Backpack', category: 'Bags', price: 60, rating: 4.7, inStock: false, sizes: ['One size'] },
  { id: 'p4', name: 'Field Watch', category: 'Watches', price: 150, rating: 4.8, inStock: true, sizes: ['38mm', '42mm'] },
  { id: 'p5', name: 'Court Sneaker', category: 'Shoes', price: 75, rating: 3.9, inStock: true, sizes: ['8', '9', '10', '11'] },
];

export function findProduct(id: string): Product | undefined {
  return products.find((p) => p.id === id);
}

export type SortOrder = 'featured' | 'price_low_high' | 'price_high_low' | 'rating';

export function sortProducts(list: Product[], order: SortOrder): Product[] {
  const copy = [...list];
  if (order === 'price_low_high') copy.sort((a, b) => a.price - b.price);
  if (order === 'price_high_low') copy.sort((a, b) => b.price - a.price);
  if (order === 'rating') copy.sort((a, b) => b.rating - a.rating);
  return copy;
}
