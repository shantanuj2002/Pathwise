import { Link, Route, Routes } from 'react-router-dom';
import { useCart } from './lib/cart';
import { HomePage } from './pages/HomePage';
import { ProductPage } from './pages/ProductPage';
import { CartPage } from './pages/CartPage';

export function App() {
  const cart = useCart();
  return (
    <>
      <header className="header">
        <Link to="/" className="logo">
          Vite Shop
        </Link>
        <nav>
          <Link to="/">Home</Link>
          <Link to="/cart">Cart{cart.count > 0 ? ` (${cart.count})` : ''}</Link>
        </nav>
      </header>
      <main>
        <Routes>
          <Route path="/" element={<HomePage />} />
          <Route path="/products/:id" element={<ProductPage />} />
          <Route path="/cart" element={<CartPage />} />
        </Routes>
      </main>
    </>
  );
}
